# Stage 1: Build
FROM node:20-alpine AS builder

WORKDIR /app

# Copy configuration files and install all dependencies
COPY package*.json tsconfig.json ./
RUN npm ci

# Copy code and build TypeScript compiler
COPY index.ts ./
RUN npm run build

# Stage 2: Production Runner
FROM node:20-alpine AS runner

WORKDIR /app

# Copy production configurations and install only production dependencies
COPY package*.json ./
RUN npm ci --only=production

# Copy compiled code from builder
COPY --from=builder /app/dist ./dist

# Set runtime variables
ENV PORT=3000
EXPOSE 3000

# Execute server
CMD ["node", "dist/index.js"]
