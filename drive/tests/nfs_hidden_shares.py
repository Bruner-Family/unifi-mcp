"""End-to-end test of patches/nfs_hidden_shares.py, run inside the built image:

docker run --rm --network none --read-only --tmpfs /tmp -v "$PWD/drive:/drive:ro" \
    --entrypoint python <image> /drive/tests/nfs_hidden_shares.py

Starts the real server with deploy/k8s/config.env as shipped, against a
stand-in NAS that, like ours, leaves one shared drive out of its list. Changes
NFS clients that have that drive, and checks what the NAS was sent.
"""

import asyncio
import copy
import datetime
import hashlib
import json
import os
import ssl
import tempfile
from pathlib import Path

import aiohttp
from aiohttp import web
from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.x509.oid import NameOID

CONFIG = Path(__file__).resolve().parent.parent / "deploy/k8s/config.env"
NAS_PORT = 8443

LISTED = "00000000-0000-4000-8000-000000000001"
HIDDEN = "00000000-0000-4000-8000-000000000002"
PERSONAL = "00000000-0000-4000-8000-000000000003"
HIDDEN_PERSONAL = "00000000-0000-4000-8000-000000000004"
BROKEN = "00000000-0000-4000-8000-000000000005"
MADE_UP = "00000000-0000-4000-8000-0000000000ff"
DRIVES = {
    LISTED: {"id": LISTED, "name": "listed", "type": "shared", "status": "active"},
    HIDDEN: {"id": HIDDEN, "name": "hidden", "type": "shared", "status": "active"},
    PERSONAL: {"id": PERSONAL, "name": "someone", "type": "personal", "status": "active"},
    HIDDEN_PERSONAL: {"id": HIDDEN_PERSONAL, "name": "someone-else", "type": "personal", "status": "active"},
}
IN_LIST = (LISTED, PERSONAL)


def grant(drive_id, permission):
    return {"id": drive_id, "permission": permission}


START = [
    {"client": "192.0.2.21", "async": False, "sharedDrives": [grant(HIDDEN, "rw"), grant(LISTED, "ro")]},
    {"client": "192.0.2.31", "async": False, "sharedDrives": [grant(HIDDEN, "rw"), grant(LISTED, "rw")]},
    {"client": "192.0.2.4", "async": True, "sharedDrives": [grant(LISTED, "rw")]},
]


class Nas:
    """The part of Drive's API that NFS changes use. ``writes`` holds every list it was sent."""

    def __init__(self):
        self.connections = copy.deepcopy(START)
        self.writes = []

    def app(self):
        v1, v2 = "/proxy/drive/api/v1", "/proxy/drive/api/v2"
        app = web.Application()
        app.router.add_post("/api/auth/login", self.login)
        app.router.add_post("/api/auth/logout", self.login)
        app.router.add_get(f"{v2}/drives", self.drives)
        app.router.add_get(f"{v2}/drives/{{id}}", self.drive)
        app.router.add_get(f"{v1}/services/nfs/settings", self.nfs)
        app.router.add_get(f"{v1}/services/nfs/advanced-settings", self.read)
        app.router.add_patch(f"{v1}/services/nfs/advanced-settings", self.write)
        app.router.add_post(f"{v1}/services/nfs/test-hostnames", self.hostnames)
        return app

    @staticmethod
    def data(value):
        return web.json_response({"err": None, "type": "single", "data": value})

    async def login(self, _):
        return web.json_response({}, headers={"X-CSRF-Token": "token"})

    async def drives(self, _):
        return web.json_response({"drives": [DRIVES[drive_id] for drive_id in IN_LIST]})

    async def drive(self, request):
        drive_id = request.match_info["id"]
        if drive_id == BROKEN:
            return web.json_response({}, status=500)
        if drive_id not in DRIVES:
            return web.json_response({}, status=404)
        return web.json_response(DRIVES[drive_id])

    async def nfs(self, _):
        return self.data({"enable": True})

    async def read(self, _):
        shown = copy.deepcopy(self.connections)
        for connection in shown:
            connection["errorCodes"] = []
            for item in connection["sharedDrives"]:
                item.update(name=DRIVES[item["id"]]["name"], status="active", encryptionStatus="unencrypted")
        return self.data({"connections": shown})

    async def write(self, request):
        self.connections = (await request.json())["connections"]
        self.writes.append(copy.deepcopy(self.connections))
        return self.data({})

    async def hostnames(self, request):
        return self.data({"hostnames": [{"hostname": name} for name in (await request.json())["hostnames"]]})


def certificate(folder):
    """A self-signed certificate for the stand-in: its TLS context and SHA-256 fingerprint."""
    key = ec.generate_private_key(ec.SECP256R1())
    name = x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, "stand-in NAS")])
    now = datetime.datetime.now(datetime.timezone.utc)
    cert = (
        x509.CertificateBuilder()
        .subject_name(name)
        .issuer_name(name)
        .public_key(key.public_key())
        .serial_number(x509.random_serial_number())
        .not_valid_before(now - datetime.timedelta(days=1))
        .not_valid_after(now + datetime.timedelta(days=1))
        .sign(key, hashes.SHA256())
    )
    pem = Path(folder, "nas.pem")
    pem.write_bytes(
        key.private_bytes(
            serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8, serialization.NoEncryption()
        )
        + cert.public_bytes(serialization.Encoding.PEM)
    )
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.load_cert_chain(pem)
    digest = hashlib.sha256(cert.public_bytes(serialization.Encoding.DER)).hexdigest().upper()
    return context, ":".join(digest[i : i + 2] for i in range(0, 64, 2))


class Mcp:
    """Just enough of an MCP client to call the server as the portal does."""

    def __init__(self, session, settings):
        self.session = session
        self.url = f"http://127.0.0.1:{settings['UNIFI_MCP_PORT']}/mcp"
        self.headers = {
            "Host": settings["UNIFI_MCP_ALLOWED_HOSTS"],
            "Accept": "application/json, text/event-stream",
        }

    async def send(self, method, params=None, *, notify=False):
        body = {"jsonrpc": "2.0", "method": method, "params": params or {}}
        if not notify:
            body["id"] = 1
        async with self.session.post(self.url, json=body, headers=self.headers) as response:
            response.raise_for_status()
            if "mcp-session-id" in response.headers:
                self.headers["Mcp-Session-Id"] = response.headers["mcp-session-id"]
            lines = [line[6:] for line in (await response.text()).splitlines() if line.startswith("data: ")]
        return json.loads(lines[-1])["result"] if lines else None

    async def start(self):
        version = "2025-11-25"
        client = {"name": "nfs-test", "version": "0"}
        for attempt in range(60):
            try:
                await self.send(
                    "initialize", {"protocolVersion": version, "capabilities": {}, "clientInfo": client}
                )
                break
            except aiohttp.ClientConnectorError:
                if attempt == 59:
                    raise
                await asyncio.sleep(0.5)
        self.headers["MCP-Protocol-Version"] = version
        await self.send("notifications/initialized", notify=True)

    async def nfs(self, action, **arguments):
        call = {"tool": f"drive_{action}_nfs_connection", "arguments": arguments}
        result = await self.send("tools/call", {"name": "drive_disrupt", "arguments": call})
        return json.loads(result["content"][0]["text"])


def find(value, key):
    """The first ``key`` anywhere in ``value``."""
    if isinstance(value, dict):
        if key in value:
            return value[key]
        value = list(value.values())
    if isinstance(value, list):
        for item in value:
            found = find(item, key)
            if found is not None:
                return found
    return None


def check(condition, what, shown=None):
    if not condition:
        raise SystemExit(f"FAILED: {what}\n{json.dumps(shown, indent=2)}")
    print(f"ok: {what}")


async def change(nas, mcp, what, action, expected, **arguments):
    """Preview, confirm without the token, confirm with it: only the last one may write."""
    before, sent = copy.deepcopy(nas.connections), len(nas.writes)

    preview = await mcp.nfs(action, **arguments)
    token = find(preview, "preview_token")
    check(preview.get("success") is True and token, f"{what}: previewed", preview)
    planned = preview["preview"].get("will_create") or preview["preview"]["proposed"]
    names = [drive.get("name") for drive in planned["shared_drives"]]
    check("hidden" in names and None not in names, f"{what}: preview names every drive", preview)
    others = [entry["client"] for entry in before if entry["client"] != arguments["client"]]
    check(preview["preview"]["unchanged_connections"] == others, f"{what}: preview lists every other client", preview)

    refused = await mcp.nfs(action, **arguments, confirm=True)
    check(refused.get("refused") == "preview_required", f"{what}: refused without its preview token", refused)
    check(len(nas.writes) == sent and nas.connections == before, f"{what}: nothing sent before that")

    done = await mcp.nfs(action, **arguments, confirm=True, preview_token=token)
    check(done.get("success") is True, f"{what}: saved with it", done)
    check(nas.writes[sent:] == [expected], f"{what}: sent once, with every other client unchanged", nas.writes[sent:])


async def refuse(nas, mcp, what, drive_id, message):
    before, sent = copy.deepcopy(nas.connections), len(nas.writes)
    for action, client in (("add", "192.0.2.50"), ("update", "192.0.2.21")):
        answer = await mcp.nfs(action, client=client, shared_drives=[grant(HIDDEN, "rw"), grant(drive_id, "ro")])
        check(
            answer.get("success") is False
            and message in answer.get("error", "")
            and find(answer, "preview_token") is None,
            f"{action} with {what}: refused",
            answer,
        )
    check(len(nas.writes) == sent and nas.connections == before, f"{what}: nothing sent")


async def scenarios(nas, mcp):
    node21, node31, other = START

    # What failed on our NAS: editing a client that has the hidden drive.
    new31 = {"client": "192.0.2.31", "async": False, "sharedDrives": [grant(HIDDEN, "ro"), grant(LISTED, "rw")]}
    await change(
        nas, mcp, "update", "update", [node21, new31, other],
        client="192.0.2.31", shared_drives=[grant(HIDDEN, "ro"), grant(LISTED, "rw")],
    )
    # Without a drive list, the client's current drives are checked and kept.
    async31 = {**new31, "async": True}
    await change(
        nas, mcp, "update of async only", "update", [node21, async31, other],
        client="192.0.2.31", async_writes=True,
    )
    new33 = {"client": "192.0.2.33", "async": False, "sharedDrives": [grant(HIDDEN, "rw")]}
    await change(
        nas, mcp, "add", "add", [node21, async31, other, new33],
        client="192.0.2.33", shared_drives=[grant(HIDDEN, "rw")],
    )

    await refuse(nas, mcp, "a made-up ID", MADE_UP, "Unknown shared drive id")
    await refuse(nas, mcp, "a value that is no ID", "../users", "Unknown shared drive id")
    await refuse(nas, mcp, "a personal drive", PERSONAL, "is a personal drive")
    await refuse(nas, mcp, "an unlisted personal drive", HIDDEN_PERSONAL, "is a personal drive")
    await refuse(nas, mcp, "a drive the NAS can't read", BROKEN, "500")


async def main():
    settings = dict(
        line.split("=", 1) for line in CONFIG.read_text().splitlines() if line and not line.startswith("#")
    )
    with tempfile.TemporaryDirectory() as folder:
        context, fingerprint = certificate(folder)
        nas = Nas()
        runner = web.AppRunner(nas.app())
        await runner.setup()
        await web.TCPSite(runner, "127.0.0.1", NAS_PORT, ssl_context=context).start()

        settings.update(
            UNIFI_DRIVE_HOST="127.0.0.1",
            UNIFI_DRIVE_PORT=str(NAS_PORT),
            UNIFI_DRIVE_SSL_FINGERPRINT=fingerprint,
            UNIFI_DRIVE_USERNAME="test",
            UNIFI_DRIVE_PASSWORD="test",
            # Here the server is not the container's main process.
            UNIFI_MCP_HTTP_FORCE="true",
        )
        log_path = Path(folder, "server.log")
        with log_path.open("wb") as log:
            server = await asyncio.create_subprocess_exec(
                "unifi-drive-mcp", env={**os.environ, **settings}, stdin=asyncio.subprocess.DEVNULL,
                stdout=log, stderr=log,
            )
        try:
            async with aiohttp.ClientSession(timeout=aiohttp.ClientTimeout(total=30)) as session:
                mcp = Mcp(session, settings)
                await mcp.start()
                await scenarios(nas, mcp)
        except BaseException:
            print(log_path.read_text()[-4000:])
            raise
        finally:
            if server.returncode is None:
                server.terminate()
            await server.wait()
            await runner.cleanup()
    print("NFS hidden drive test passed")


if __name__ == "__main__":
    asyncio.run(main())
