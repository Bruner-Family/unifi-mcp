# Checks once live

Tick each one in a PR when it passes.

- [ ] `curl -sI https://unifi-mcp.bruner.family/mcp` without a token is
      redirected to Access sign-in or refused; it never reaches the server.
- [ ] `https://unifi-mcp.bruner.family/anything-else` returns 404 from the
      tunnel.
- [ ] A request with a valid token for a different Access app is rejected by
      cloudflared (403).
- [ ] `curl -s https://home-mcp.bruner.family/mcp` from a non-Anthropic
      address is blocked by the WAF rule.
- [ ] In Claude, the meta-tools appear, including `unifi_unifi_change` and
      `unifi_unifi_disrupt`.
- [x] `unifi_unifi_read` with `unifi_list_devices` returns devices.
- [ ] `unifi_unifi_read` with `unifi_reboot_device` is refused with
      `wrong_tool`, and nothing is sent to the console.
- [ ] `unifi_unifi_change` with a harmless tool (such as `unifi_locate_device`)
      without `confirm` returns a preview with a `preview_token` and changes
      nothing; confirming without that token is refused.
- [ ] `unifi_forget_client`, run through the meta-tool its `run_with` names, is refused by the
      destructive gate, preview included.
- [ ] With a wrong `UNIFI_NETWORK_SSL_FINGERPRINT`, the server logs a
      certificate mismatch and does not log in (then put the right one back).
- [ ] From a pod in another namespace, nothing answers on the unifi-mcp pod's
      IP at port 3000.
- [ ] The tools Claude uses most answer within the portal's 60-second limit
      (statistics and events are the slowest).
