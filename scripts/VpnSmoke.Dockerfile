FROM debian:bookworm-slim
RUN apt-get update -q && apt-get install -y --no-install-recommends openvpn openssh-client ca-certificates coreutils iproute2 && rm -rf /var/lib/apt/lists/*
