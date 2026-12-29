FROM node:24-alpine

ENV NODE_ENV=production
WORKDIR /app

COPY package.json ./
RUN npm install --omit=dev

COPY dispatcher.mjs index.mjs ./
USER node
CMD ["node", "index.mjs"]
