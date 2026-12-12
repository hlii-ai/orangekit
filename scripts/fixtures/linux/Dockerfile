# Consumer/bench environment for `npm run test:linux`: Debian 12 · mawk (default awk) · GNU tools · LANG unset.
FROM node:22-bookworm-slim
RUN apt-get update && apt-get install -y --no-install-recommends jq python3 git ca-certificates mawk \
 && rm -rf /var/lib/apt/lists/* && awk -W version 2>&1 | head -1 | grep -q mawk
ENV LANG= LC_ALL=
