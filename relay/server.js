// Remington VR relay: rooms of up to 4 players, host gets a 4-letter code.
// Text frames (JSON) = lobby control. Binary frames = game packets:
//   client -> relay : [target u8][payload]   target 0 = everyone else in the room
//   relay -> client : [sender u8][payload]
const http = require("http");
const { WebSocketServer } = require("ws");

const PORT = process.env.PORT || 8080;
const MAX_PLAYERS = 4;
const LETTERS = "ABCDEFGHJKLMNPQRSTUVWXYZ"; // no I / O
const rooms = new Map(); // code -> { code, peers: Map<id, ws>, hostId }

const server = http.createServer((req, res) => {
  res.writeHead(200, { "content-type": "text/plain" });
  res.end(`remington-vr relay ok - ${rooms.size} room(s)\n`);
});
const wss = new WebSocketServer({ server, maxPayload: 256 * 1024 });

function newCode() {
  for (let t = 0; t < 1000; t++) {
    let c = "";
    for (let i = 0; i < 4; i++) c += LETTERS[Math.floor(Math.random() * LETTERS.length)];
    if (!rooms.has(c)) return c;
  }
  throw new Error("no free room code");
}
function sendJson(ws, obj) {
  if (ws.readyState === 1) ws.send(JSON.stringify(obj));
}
function peerList(room) {
  return [...room.peers.entries()].map(([id, w]) => ({ id, name: w.name }));
}
function leave(ws) {
  const room = ws.room;
  if (!room) return;
  ws.room = null;
  room.peers.delete(ws.id);
  if (ws.id === room.hostId) {
    for (const p of room.peers.values()) {
      sendJson(p, { op: "room_closed" });
      p.room = null;
      p.close();
    }
    rooms.delete(room.code);
  } else {
    for (const p of room.peers.values()) sendJson(p, { op: "peer_left", id: ws.id });
  }
}

wss.on("connection", (ws) => {
  ws.isAlive = true;
  ws.on("pong", () => (ws.isAlive = true));
  ws.on("message", (data, isBinary) => {
    if (isBinary) {
      const room = ws.room;
      if (!room || data.length < 1) return;
      const target = data[0];
      const out = Buffer.allocUnsafe(data.length);
      data.copy(out, 1, 1);
      out[0] = ws.id;
      if (target === 0) {
        for (const [id, p] of room.peers) if (id !== ws.id && p.readyState === 1) p.send(out, { binary: true });
      } else {
        const p = room.peers.get(target);
        if (p && p.readyState === 1) p.send(out, { binary: true });
      }
      return;
    }
    let msg;
    try { msg = JSON.parse(data.toString()); } catch { return; }
    const name = String(msg.name || "player").slice(0, 20);
    if (msg.op === "host" && !ws.room) {
      const code = newCode();
      const room = { code, peers: new Map(), hostId: 1 };
      rooms.set(code, room);
      ws.id = 1; ws.name = name; ws.room = room;
      room.peers.set(1, ws);
      sendJson(ws, { op: "welcome", id: 1, host: 1, room: code, peers: peerList(room) });
    } else if (msg.op === "join" && !ws.room) {
      const room = rooms.get(String(msg.room || "").toUpperCase().trim());
      if (!room) return sendJson(ws, { op: "error", msg: "No room with that code" });
      if (room.peers.size >= MAX_PLAYERS) return sendJson(ws, { op: "error", msg: "Room is full (4 players)" });
      let id = 2;
      while (room.peers.has(id)) id++;
      ws.id = id; ws.name = name; ws.room = room;
      room.peers.set(id, ws);
      sendJson(ws, { op: "welcome", id, host: room.hostId, room: room.code, peers: peerList(room) });
      for (const [pid, p] of room.peers) if (pid !== id) sendJson(p, { op: "peer_join", id, name });
    } else if (msg.op === "leave") {
      leave(ws);
    }
  });
  ws.on("close", () => leave(ws));
  ws.on("error", () => leave(ws));
});

setInterval(() => {
  for (const ws of wss.clients) {
    if (!ws.isAlive) { ws.terminate(); continue; }
    ws.isAlive = false;
    ws.ping();
  }
}, 20000);

server.listen(PORT, () => console.log("relay listening on", PORT));
