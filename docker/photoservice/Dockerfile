# Use the stable PowerShell release and keep the installer out of the runtime image.
FROM scratch AS package
ADD --checksum=sha256:dba28fb5352c8f4a305ef5bdcbfac321419adb11183197e8a33b5aaf0b75c6e2 \
    https://github.com/PowerShell/PowerShell/releases/download/v7.6.11/powershell_7.6.11-1.deb_amd64.deb /powershell.deb

FROM ubuntu:24.04
RUN --mount=from=package,source=/powershell.deb,target=/tmp/powershell.deb \
    apt-get update && \
    DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends ca-certificates /tmp/powershell.deb && \
    rm -rf /var/lib/apt/lists/*
