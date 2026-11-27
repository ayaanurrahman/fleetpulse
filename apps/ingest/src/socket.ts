import { Server } from 'socket.io';
import { createServer } from 'http';
import { jwtVerify } from 'jose';

const accessSecret = new TextEncoder().encode(process.env.JWT_SECRET || 'fallback-secret');

export let io: Server;

export function startSocketServer() {
  const httpServer = createServer((req, res) => {
    // Internal endpoint for Next.js API routes to trigger broadcasts
    if (req.method === 'POST' && req.url === '/api/broadcast') {
      let body = '';
      req.on('data', chunk => { body += chunk.toString(); });
      req.on('end', () => {
        try {
          const { room, event, payload } = JSON.parse(body);
          if (io && room && event) {
            io.to(room).emit(event, payload);
            res.writeHead(200).end('OK');
            return;
          }
        } catch (e) {
          console.error('Broadcast error', e);
        }
        res.writeHead(400).end('Bad Request');
      });
    } else {
      res.writeHead(404).end();
    }
  });
  
  io = new Server(httpServer, {
    cors: {
      origin: 'http://localhost:3000',
      credentials: true,
    },
  });

  io.use(async (socket, next) => {
    try {
      const rawCookies = socket.handshake.headers.cookie || '';
      const tokenMatch = rawCookies.match(/(?:^|;\s*)access_token=([^;]*)/);
      const token = tokenMatch ? tokenMatch[1] : null;

      if (!token) return next(new Error('Unauthorized: No token'));

      const { payload } = await jwtVerify(token, accessSecret);
      socket.data.user = payload;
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
