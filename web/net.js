// The other end of the WebAssembly port's network cable (wasm/net.c).
//
// RubyOS has a whole network stack in Ruby (lib/net), and its card sends
// real Ethernet frames. A web page cannot put frames on a network, so this
// plays the router those frames would reach, at 10.0.2.2:
//
// - ARP, DHCP and ping of the router are answered here.
// - A DNS question is passed on, as it is, to a DNS-over-HTTPS server, and
//   the server's answer goes back as it came.
// - An NTP question is answered from this computer's clock.
// - A TCP connection to port 80 ends here: the HTTP request in it is made
//   again with fetch, over HTTPS, and the answer goes back down the
//   connection. So RubyOS reaches the servers that let other sites' pages
//   read them (CORS), and no others.
//
// Each RubyOS instance gets its own router connection (its own cells, ring
// buffers, packet counter and TCP connection table).

// the cells, in 32-bit words (wasm/net.c)
const TO_PAGE = 0;
const FROM_PAGE = 1;
const SLOTS = 2;
const SLOT_SIZE = 3;
const RING_HEADER_BYTES = 8; // frames written, frames read

const POLL_MS = 4;
const DNS_OVER_HTTPS = 'https://cloudflare-dns.com/dns-query';

const ROUTER_MAC = [0x52, 0x55, 0x0A, 0x00, 0x02, 0x02];
const BROADCAST_MAC = [0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF];
const ROUTER = [10, 0, 2, 2];
const DNS_SERVER = [10, 0, 2, 3];
const CLIENT = [10, 0, 2, 15];
const NETMASK = [255, 255, 255, 0];
const EVERYONE = [255, 255, 255, 255];

const TYPE_IPV4 = 0x0800;
const TYPE_ARP = 0x0806;
const ICMP = 1;
const TCP = 6;
const UDP = 17;

const DHCP_MAGIC = [0x63, 0x82, 0x53, 0x63];
const DHCP_OPTIONS_AT = 240;
const DHCP_KIND = 53;
const DHCP_OFFER = 2;
const DHCP_CONFIRM = 5;
const A_DAY = 86400;

const NTP_SERVER_VERSION_4 = 0x24;
const FROM_1900_TO_1970 = 2208988800;

const FIN = 0x01;
const SYN = 0x02;
const RST = 0x04;
const PUSH = 0x08;
const ACK = 0x10;
const SEGMENT_BYTES = 1460;
const IN_FLIGHT_SEGMENTS = 8;

// --- bytes ---

const u16 = (bytes, at) => (bytes[at] << 8) | bytes[at + 1];
const u32 = (bytes, at) => ((bytes[at] << 24) | (bytes[at + 1] << 16) | (bytes[at + 2] << 8) | bytes[at + 3]) >>> 0;
const from16 = (value) => [(value >> 8) & 0xFF, value & 0xFF];
const from32 = (value) => [(value >>> 24) & 0xFF, (value >>> 16) & 0xFF, (value >>> 8) & 0xFF, value & 0xFF];
const same = (first, second) => first.length === second.length && first.every((byte, i) => byte === second[i]);
const text = (bytes) => new TextDecoder().decode(new Uint8Array(bytes));

// the Internet checksum of the bytes, continuing a sum
function checksum(bytes, sum = 0) {
  let total = sum;
  for (let i = 0; i < bytes.length; i += 2) total += (bytes[i] << 8) | (bytes[i + 1] ?? 0);
  while (total > 0xFFFF) total = (total & 0xFFFF) + (total >>> 16);
  return total ^ 0xFFFF;
}

function dhcpKind(message) {
  for (let at = DHCP_OPTIONS_AT; at + 1 < message.length && message[at] !== 255; at += 2 + message[at + 1]) {
    if (message[at] === DHCP_KIND) return message[at + 2];
  }
  return 0;
}

function ntpAnswer(question) {
  const milliseconds = Date.now();
  const stamp = [...from32(Math.floor(milliseconds / 1000) + FROM_1900_TO_1970),
    ...from32(Math.floor(((milliseconds % 1000) / 1000) * 0x100000000))];
  const answer = new Array(48).fill(0);
  answer.splice(0, 4, NTP_SERVER_VERSION_4, 3, 0, 0xEC); // a server two steps from this clock, precise to a millisecond
  answer.splice(12, 4, ...'PAGE'.split('').map((letter) => letter.charCodeAt(0)));
  answer.splice(16, 8, ...stamp);
  answer.splice(24, 8, ...question.slice(40, 48)); // when the client sent its question
  answer.splice(32, 8, ...stamp);
  answer.splice(40, 8, ...stamp);
  return answer;
}

function httpAnswer(status, reason, type, body) {
  const head = `HTTP/1.0 ${status} ${reason}\r\nContent-Type: ${type}\r\nContent-Length: ${body.length}\r\n`
    + 'Connection: close\r\nVia: 1.0 the page (fetch over HTTPS)\r\n\r\n';
  return [...new TextEncoder().encode(head), ...body];
}

// Starts being the router. log is told what it does, a line at a time.
export function connectNetwork(kernelMemory, cellsAddress, log) {
  const memory = kernelMemory;
  const cells = cellsAddress / 4; // the cells' index in 32-bit words
  const say = typeof log === 'function' ? log : () => {};
  const waiting = []; // frames for RubyOS that found the ring full
  const connections = new Map();
  let packetNumber = 1;
  let destroyed = false;

  // --- the cable: two rings of frames in the kernel's memory ---

  function ring(which) {
    const words = new Int32Array(memory.buffer);
    const address = words[cells + which];
    return { words, counters: address / 4, slots: address + RING_HEADER_BYTES, slotCount: words[cells + SLOTS],
      slotBytes: words[cells + SLOT_SIZE] };
  }

  function framesFromRubyOS() {
    if (destroyed) return [];
    const { words, counters, slots, slotCount, slotBytes } = ring(TO_PAGE);
    const frames = [];
    let read = Atomics.load(words, counters + 1);
    while (read !== Atomics.load(words, counters)) {
      const slot = slots + (((read >>> 0) % slotCount) * slotBytes);
      const length = new DataView(memory.buffer).getUint32(slot, true);
      frames.push(Array.from(new Uint8Array(memory.buffer, slot + 4, length)));
      read += 1;
      Atomics.store(words, counters + 1, read);
    }
    return frames;
  }

  function fillRing() {
    if (destroyed || !waiting.length) return;
    const { words, counters, slots, slotCount, slotBytes } = ring(FROM_PAGE);
    let written = Atomics.load(words, counters);
    while (waiting.length && written - Atomics.load(words, counters + 1) < slotCount) {
      const frame = waiting.shift();
      const slot = slots + (((written >>> 0) % slotCount) * slotBytes);
      new DataView(memory.buffer).setUint32(slot, frame.length, true);
      new Uint8Array(memory.buffer, slot + 4, frame.length).set(frame);
      written += 1;
      Atomics.store(words, counters, written);
    }
  }

  // --- building what the router sends ---

  function sendFrame(destinationMac, type, payload) {
    if (destroyed) return;
    waiting.push([...destinationMac, ...ROUTER_MAC, ...from16(type), ...payload]);
    fillRing();
  }

  function sendIp(protocol, source, destination, payload, destinationMac) {
    const header = [0x45, 0, ...from16(20 + payload.length), ...from16(packetNumber), 0x40, 0, 64, protocol, 0, 0,
      ...source, ...destination];
    packetNumber = (packetNumber + 1) & 0xFFFF;
    header.splice(10, 2, ...from16(checksum(header)));
    sendFrame(destinationMac, TYPE_IPV4, [...header, ...payload]);
  }

  // with no checksum, which UDP over IPv4 allows
  function sendUdp(source, sourcePort, destination, destinationPort, payload, destinationMac) {
    const datagram = [...from16(sourcePort), ...from16(destinationPort), ...from16(8 + payload.length), 0, 0, ...payload];
    sendIp(UDP, source, destination, datagram, destinationMac);
  }

  // --- ARP: the router answers for every address but RubyOS's own ---

  function handleArp(frame) {
    const request = u16(frame, 20) === 1;
    const senderMac = frame.slice(22, 28);
    const sender = frame.slice(28, 32);
    const target = frame.slice(38, 42);
    if (!request || same(target, sender)) return;
    sendFrame(senderMac, TYPE_ARP, [0, 1, 8, 0, 6, 4, 0, 2, ...ROUTER_MAC, ...target, ...senderMac, ...sender]);
  }

  // --- DHCP: one address to give, always the same ---

  function handleDhcp(message) {
    const kind = dhcpKind(message);
    if (kind !== 1 && kind !== 3) return; // "who gives me an address?" and "I take this one"
    const reply = new Array(DHCP_OPTIONS_AT).fill(0);
    reply.splice(0, 4, 2, 1, 6, 0);
    reply.splice(4, 4, ...message.slice(4, 8));     // the client's transaction
    reply.splice(10, 2, 0x80, 0);                   // answered to everyone
    reply.splice(16, 4, ...CLIENT);
    reply.splice(20, 4, ...ROUTER);
    reply.splice(28, 6, ...message.slice(28, 34));  // the client's card
    reply.splice(236, 4, ...DHCP_MAGIC);
    reply.push(DHCP_KIND, 1, kind === 1 ? DHCP_OFFER : DHCP_CONFIRM, 54, 4, ...ROUTER, 1, 4, ...NETMASK, 3, 4, ...ROUTER,
      6, 4, ...DNS_SERVER, 51, 4, ...from32(A_DAY), 255);
    if (kind === 3) say(`router: gave RubyOS the address ${CLIENT.join('.')}`);
    sendUdp(ROUTER, 67, EVERYONE, 68, reply, BROADCAST_MAC);
  }

  // --- DNS: the question goes to a DNS-over-HTTPS server as it is ---

  async function handleDns(question, reply) {
    try {
      const response = await fetch(DNS_OVER_HTTPS, {
        method: 'POST',
        headers: { 'Content-Type': 'application/dns-message', Accept: 'application/dns-message' },
        body: new Uint8Array(question),
      });
      if (!response.ok) throw new Error(`${response.status}`);
      reply([...new Uint8Array(await response.arrayBuffer())]);
    } catch (error) {
      if (destroyed) return;
      say(`router: the DNS server could not be reached (${error.message})`);
      const failed = question.slice();
      failed[2] |= 0x80;                    // an answer
      failed[3] = (failed[3] & 0xF0) | 2;   // "server failure"
      reply(failed);
    }
  }

  // --- TCP: connections end here, and their HTTP requests are made again with fetch ---

  function sendSegment(connection, flags, payload = [], options = []) {
    if (destroyed) return;
    const { client, clientMac, clientPort, server, serverPort } = connection;
    const header = [...from16(serverPort), ...from16(clientPort), ...from32(connection.sendNext),
      ...from32(connection.receiveNext), ((20 + options.length) / 4) << 4, flags, 0xFF, 0xFF, 0, 0, 0, 0, ...options];
    const segment = [...header, ...payload];
    const pseudoHeader = [...server, ...client, 0, TCP, ...from16(segment.length)];
    segment.splice(16, 2, ...from16(checksum(segment, 0xFFFF ^ checksum(pseudoHeader))));
    sendIp(TCP, server, client, segment, clientMac);
    connection.sendNext = (connection.sendNext + payload.length + (flags & (SYN | FIN) ? 1 : 0)) >>> 0;
  }

  // sends the answer on as far as the client has confirmed, then closes
  function sendAnswer(connection) {
    if (destroyed) return;
    const { answer } = connection;
    if (!answer) return;
    while (connection.sent < answer.length && connection.sent - connection.confirmed < IN_FLIGHT_SEGMENTS * SEGMENT_BYTES) {
      const piece = answer.slice(connection.sent, connection.sent + SEGMENT_BYTES);
      sendSegment(connection, ACK | PUSH, piece);
      connection.sent += piece.length;
    }
    if (connection.sent === answer.length && !connection.finished) {
      connection.finished = true;
      sendSegment(connection, FIN | ACK);
    }
  }

  // The request RubyOS sent, made again by the browser. Only servers that allow
  // pages of other sites to read them answer this way.
  async function fetchFor(connection) {
    const [requestLine, ...headerLines] = text(connection.request).split('\r\n');
    const [method, path] = requestLine.split(' ');
    const host = headerLines.map((line) => line.split(/:\s*/)).find(([name]) => name.toLowerCase() === 'host')?.[1];
    const url = `https://${host}${path}`;
    try {
      if (method !== 'GET' || !host) throw new Error('only GET requests with a Host are carried');
      const response = await fetch(url, { cache: 'no-store' });
      const body = new Uint8Array(await response.arrayBuffer());
      if (destroyed) return;
      say(`router: GET ${url}: ${response.status}, ${body.length} bytes`);
      connection.answer = httpAnswer(response.status, response.statusText || 'OK',
        response.headers.get('Content-Type') || 'application/octet-stream', body);
    } catch (error) {
      if (destroyed) return;
      say(`router: GET ${url} failed: ${error.message}`);
      const reason = `The page could not fetch ${url} for RubyOS (${error.message}).\n`
        + 'In the browser RubyOS reaches only servers that let other sites read them (CORS).\n';
      connection.answer = httpAnswer(502, 'Bad Gateway', 'text/plain', new TextEncoder().encode(reason));
    }
    sendAnswer(connection);
  }

  function openConnection(key, packet, segment) {
    const connection = {
      client: packet.source, clientMac: packet.sourceMac, clientPort: segment.sourcePort,
      server: packet.destination, serverPort: segment.destinationPort,
      sendNext: Math.floor(Math.random() * 0x100000000) >>> 0, receiveNext: (segment.sequence + 1) >>> 0,
      request: [], answer: null, sent: 0, confirmed: 0, answerStart: 0, finished: false, fetching: false,
    };
    if (segment.destinationPort !== 80) { // nothing listens there
      connection.sendNext = 0;
      sendSegment(connection, RST | ACK);
      return;
    }
    connections.set(key, connection);
    sendSegment(connection, SYN | ACK, [], [2, 4, ...from16(SEGMENT_BYTES)]);
    connection.answerStart = connection.sendNext;
  }

  function handleTcp(packet) {
    const bytes = packet.payload;
    const headerBytes = (bytes[12] >> 4) * 4;
    const segment = { sourcePort: u16(bytes, 0), destinationPort: u16(bytes, 2), sequence: u32(bytes, 4),
      confirmed: u32(bytes, 8), flags: bytes[13], data: bytes.slice(headerBytes) };
    const key = `${segment.sourcePort}>${packet.destination.join('.')}:${segment.destinationPort}`;
    const connection = connections.get(key);
    if (!connection) {
      if (segment.flags & SYN) openConnection(key, packet, segment);
      return;
    }
    if (segment.flags & RST) { connections.delete(key); return; }
    if (segment.flags & ACK) connection.confirmed = Math.max(connection.confirmed, (segment.confirmed - connection.answerStart) | 0);
    const inOrder = segment.sequence === connection.receiveNext;
    if (inOrder && segment.data.length) {
      connection.request.push(...segment.data);
      connection.receiveNext = (connection.receiveNext + segment.data.length) >>> 0;
    }
    if (inOrder && segment.flags & FIN) connection.receiveNext = (connection.receiveNext + 1) >>> 0;
    if (segment.data.length || segment.flags & FIN) sendSegment(connection, ACK);
    if (inOrder && segment.flags & FIN && connection.finished) { connections.delete(key); return; }
    if (!connection.fetching && text(connection.request).includes('\r\n\r\n')) {
      connection.fetching = true;
      fetchFor(connection);
    }
    sendAnswer(connection);
  }

  // --- what arrives from RubyOS ---

  function handleUdp(packet) {
    const bytes = packet.payload;
    const sourcePort = u16(bytes, 0);
    const destinationPort = u16(bytes, 2);
    const data = bytes.slice(8, u16(bytes, 4));
    const reply = (answer) => sendUdp(packet.destination, destinationPort, packet.source, sourcePort, answer, packet.sourceMac);
    if (destinationPort === 67) handleDhcp(data);
    else if (destinationPort === 53) handleDns(data, reply);
    else if (destinationPort === 123) {
      say("router: answered a question for the time from this computer's clock");
      reply(ntpAnswer(data));
    }
  }

  // ping: the router and its DNS server answer; the page has no way to ping anything else
  function handleIcmp(packet) {
    const message = packet.payload;
    const here = same(packet.destination, ROUTER) || same(packet.destination, DNS_SERVER);
    if (message[0] !== 8 || !here) return;
    const reply = [0, 0, 0, 0, ...message.slice(4)];
    reply.splice(2, 2, ...from16(checksum(reply)));
    sendIp(ICMP, packet.destination, packet.source, reply, packet.sourceMac);
  }

  function handleFrame(frame) {
    if (destroyed) return;
    const type = u16(frame, 12);
    if (type === TYPE_ARP) { handleArp(frame); return; }
    if (type !== TYPE_IPV4 || frame[14] >> 4 !== 4) return;
    const headerBytes = (frame[14] & 0x0F) * 4;
    const packet = { sourceMac: frame.slice(6, 12), source: frame.slice(26, 30), destination: frame.slice(30, 34),
      payload: frame.slice(14 + headerBytes, 14 + u16(frame, 16)) };
    const protocol = frame[23];
    if (protocol === ICMP) handleIcmp(packet);
    else if (protocol === UDP) handleUdp(packet);
    else if (protocol === TCP) handleTcp(packet);
  }

  const timer = setInterval(() => {
    if (destroyed) return;
    framesFromRubyOS().forEach(handleFrame);
    fillRing();
  }, POLL_MS);

  return {
    destroy() {
      destroyed = true;
      clearInterval(timer);
      waiting.length = 0;
      connections.clear();
    },
  };
}
