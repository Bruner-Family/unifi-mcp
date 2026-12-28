# syntax=docker/dockerfile:1
# UniFi Drive MCP server (sirkirby/unifi-mcp, apps/drive), rebuilt from its PyPI
# release with every dependency hash-pinned and one patch (patches/), run as a
# non-root user.
# requirements.txt is generated from requirements.in; see README.md.
ARG PYTHON_IMAGE=python:3.13-slim@sha256:608ead88b4be5e5f73e861b3fc7cc07076c9565a907051140a252e4d7be36534

FROM ${PYTHON_IMAGE} AS build
ENV PIP_DISABLE_PIP_VERSION_CHECK=1 PIP_NO_CACHE_DIR=1
COPY requirements.txt /tmp/requirements.txt
RUN python -m venv /opt/venv \
 && /opt/venv/bin/pip install --require-hashes --no-deps --only-binary=:all: -r /tmp/requirements.txt \
 && /opt/venv/bin/pip check
COPY patches/ /tmp/patches/
RUN /opt/venv/bin/python /tmp/patches/nfs_hidden_shares.py

FROM ${PYTHON_IMAGE}
COPY --from=build /opt/venv /opt/venv
ENV PATH=/opt/venv/bin:$PATH \
    PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    HOME=/tmp
USER 65532:65532
EXPOSE 3004
ENTRYPOINT ["unifi-drive-mcp"]
