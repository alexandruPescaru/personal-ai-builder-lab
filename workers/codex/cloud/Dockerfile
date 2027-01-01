FROM node:24-bookworm-slim
WORKDIR /app
COPY cloud/package*.json cloud/
RUN npm ci --prefix cloud --omit=dev --ignore-scripts --no-audit --no-fund
COPY managed.mjs sandbox.mjs worker.mjs diagnostics.mjs ./
COPY cloud/*.mjs cloud/
ENV PATH="/app/cloud/node_modules/.bin:${PATH}"
USER node
RUN codex --version
CMD ["node","cloud/index.mjs"]
