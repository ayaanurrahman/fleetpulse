#!/usr/bin/env bash
set -eu

echo "▶ Removing the problematic 'cookie' dependency..."
pnpm --filter @fleetpulse/ingest remove cookie @types/cookie

echo "▶ Updating socket.ts with native cookie parsing..."
cat > apps/ingest/src/socket.ts <<'EOF'
import { Server } from 'socket.io';
import { createServer } from 'http';
import { jwtVerify } from 'jose';

const accessSecret = new TextEncoder().encode(process.env.JWT_SECRET || 'fallback-secret');

export let io: Server;

export function startSocketServer() {
  const httpServer = createServer();
  
  io = new Server(httpServer, {
    cors: {
      origin: 'http://localhost:3000', // In production, this should be your web URL
      credentials: true,
    },
  });

  // Authenticate the socket connection using the httpOnly cookie
  io.use(async (socket, next) => {
    try {
      const rawCookies = socket.handshake.headers.cookie || '';
      
      // Native cookie parsing (extracts access_token)
      const tokenMatch = rawCookies.match(/(?:^|;\s*)access_token=([^;]*)/);
      const token = tokenMatch ? tokenMatch[1] : null;

      if (!token) return next(new Error('Unauthorized: No token'));

      const { payload } = await jwtVerify(token, accessSecret);
      socket.data.user = payload; // Contains sub (userId), orgId, role
      next();
    } catch {
      next(new Error('Unauthorized: Invalid token'));
    }
  });

  io.on('connection', (socket) => {
    const user = socket.data.user;
    const room = `org:${user.orgId}`;
    
    socket.join(room);
    console.log(`[socket] Client connected to ${room} (User: ${user.sub})`);

    socket.on('disconnect', () => {
      console.log(`[socket] Client disconnected from ${room}`);
    });
  });

  httpServer.listen(9091, () => {
    console.log('[socket] Gateway running on http://localhost:9091');
  });
}
EOF

echo "▶ Validating types and linting..."
pnpm typecheck
pnpm lint

# Auto-commit
if [ -d .git ]; then
  echo "▶ git commit"
  git add -A
  git commit -qm "Phase 4 Fix: Native cookie parsing to avoid dependency issues"
fi

echo ""
echo "✅  Phase 4 successfully patched!"
echo "Run 'pnpm dev' and test the realtime flow!"