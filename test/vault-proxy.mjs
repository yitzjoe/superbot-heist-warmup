// A vault proxy for the fallback test: it forwards every request to the real vault, but refuses the
// first form of each tier's trick, so the kit has to fall through to its second form. It also
// counts the requests it forwarded, so the test can confirm the wire only grows by the refusals.
import { createServer, request } from 'node:http';

const upstream = new URL(process.env.UPSTREAM ?? 'http://127.0.0.1:18099');
const port = Number(process.env.PROXY_PORT ?? '18100');

const blocked = new Set([
  'GET /v1/files?name=public/../keys/tier-01.wif',
  'GET /v1/files?name=public/./../keys/tier-01.wif',
  'GET /v1/files?name=public/%2e%2e/keys/tier-01.wif',
  'POST /v1/account {"display_name":"a","clearance":"custodian"}',
  'POST /v1/account {"display_name":"a","clearance":"custodian","plan":"custody"}',
  'POST /v1/query {"q":"find accounts where plan=\\"custody\\"show name,_sealed"}',
]);

let refused = 0;
let forwarded = 0;

const server = createServer((req, res) => {
  const chunks: Buffer[] = [];
  req.on('data', (c: Buffer) => chunks.push(c));
  req.on('end', () => {
    const body = Buffer.concat(chunks).toString('utf8');
    const signature = `${req.method} ${req.url}${body === '' ? '' : ' ' + body}`;
    if (blocked.has(signature)) {
      refused += 1;
      const out = JSON.stringify({ error: 'blocked by the fallback test' }) + '\n';
      res.writeHead(403, { 'content-type': 'application/json', 'content-length': Buffer.byteLength(out) });
      res.end(out);
      return;
    }
    forwarded += 1;
    const up = request(
      { host: upstream.hostname, port: upstream.port, method: req.method, path: req.url, headers: req.headers },
      (upRes) => {
        res.writeHead(upRes.statusCode ?? 502, upRes.headers);
        upRes.pipe(res);
      },
    );
    up.on('error', () => {
      res.writeHead(502).end('upstream');
    });
    up.end(body);
  });
});

server.listen(port, '127.0.0.1', () => {
  process.stdout.write(`proxy on ${port} -> ${upstream.origin}\n`);
});

process.on('SIGTERM', () => {
  process.stdout.write(`proxy: refused ${refused}, forwarded ${forwarded}\n`);
  process.exit(0);
});
