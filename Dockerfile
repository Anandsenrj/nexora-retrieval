FROM node:22-bookworm-slim AS local
RUN apt-get update && apt-get install -y --no-install-recommends poppler-utils ca-certificates && rm -rf /var/lib/apt/lists/*
WORKDIR /app
COPY --chown=node:node package.json ./
COPY --chown=node:node src ./src
COPY --chown=node:node public ./public
RUN mkdir -p /app/data && chown node:node /app/data
USER node
ENV HOST=0.0.0.0 PORT=8080 MODE=local
EXPOSE 8080
CMD ["node","src/server.js"]
FROM local AS cloud
USER root
RUN npm install --omit=dev --no-audit --no-fund && npm cache clean --force
USER node
ENV MODE=cloud
