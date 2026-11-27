# Toon Front match server for Railway: the headless game as an authoritative server on $PORT (WebSocket; Railway's
# edge adds TLS, so clients join with wss://<domain>). Built from a git archive of this repo.
FROM debian:bookworm-slim
RUN apt-get update && apt-get install -y --no-install-recommends libfontconfig1 ca-certificates tini && rm -rf /var/lib/apt/lists/*
COPY godot /usr/local/bin/godot
COPY game /game
# import once at build time, so a wake from sleep starts the match in seconds
RUN godot --headless --path /game --import >/dev/null 2>&1 || true; test -d /game/.godot/imported
EXPOSE 8080
ENTRYPOINT ["/usr/bin/tini", "--"]
CMD ["sh", "-c", "exec godot --headless --path /game --script res://scripts/rooms/room_host_main.gd -- port=${PORT:-8080} bind=0.0.0.0 transport=ws"]
