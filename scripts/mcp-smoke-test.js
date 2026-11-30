#!/usr/bin/env node
// End-to-end check of the MCP server that ships inside MiniMax Design.
//
// Speaks the MCP stdio transport to the app's own server and asserts:
//   1. initialize handshake
//   2. tools/list returns the hub tool set
//   3. a live read tool call succeeds against the running gateway
//   4. plan_write creates a plan file in a scratch project and reads it back
//
// Usage: node scripts/mcp-smoke-test.js [--no-write]
// Requires the app to be running (gateway on GATEWAY_URL, default :8001).
const { spawn } = require('node:child_process');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');

const GATEWAY = process.env.GATEWAY_URL || 'http://127.0.0.1:8001';
const WRITE = !process.argv.includes('--no-write');
const repoRoot = path.resolve(__dirname, '..');

function findServer() {
  const candidates = [
    process.env.MINIMAX_DESIGN_HOME,
    '/opt/MiniMax Design',
    '/opt/MiniMax Design Freebuff',
    path.join(repoRoot, 'packages/linux-unpacked'),
    path.join(repoRoot, 'packages-freebuff/linux-unpacked'),
  ].filter(Boolean);
  for (const dir of candidates) {
    const server = path.join(dir, 'resources/mcp-tools/dist/main.js');
    if (fs.existsSync(server)) return { dir, server };
  }
  throw new Error(
    `cannot find MiniMax Design MCP server; looked in:\n  ${candidates.join('\n  ')}`,
  );
}

function pass(msg) {
  console.log(`PASS  ${msg}`);
}
function fail(msg, detail) {
  console.log(`FAIL  ${msg}`);
  if (detail) console.log(String(detail).split('\n').slice(-20).join('\n'));
  process.exitCode = 1;
}

const { dir, server } = findServer();
console.log(`app:     ${dir}`);
console.log(`server:  ${server}`);
console.log(`gateway: ${GATEWAY}`);
console.log('');

const child = spawn(process.env.NODE_BIN || 'node', [server], {
  env: { ...process.env, GATEWAY_URL: GATEWAY },
  stdio: ['pipe', 'pipe', 'pipe'],
});

let buf = '';
let stderr = '';
const pending = new Map();
let nextId = 1;

child.stderr.on('data', (d) => {
  stderr += d.toString();
  if (stderr.length > 20000) stderr = stderr.slice(-20000);
});

child.stdout.on('data', (chunk) => {
  buf += chunk.toString();
  let nl;
  while ((nl = buf.indexOf('\n')) !== -1) {
    const line = buf.slice(0, nl).trim();
    buf = buf.slice(nl + 1);
    if (!line) continue;
    let msg;
    try {
      msg = JSON.parse(line);
    } catch {
      continue;
    }
    if (msg.id !== undefined && pending.has(msg.id)) {
      const resolve = pending.get(msg.id);
      pending.delete(msg.id);
      resolve(msg);
    }
  }
});

function request(method, params, timeoutMs = 60000) {
  const id = nextId++;
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => {
      pending.delete(id);
      reject(new Error(`timeout waiting for ${method}`));
    }, timeoutMs);
    pending.set(id, (msg) => {
      clearTimeout(timer);
      resolve(msg);
    });
    child.stdin.write(JSON.stringify({ jsonrpc: '2.0', id, method, params }) + '\n');
  });
}

async function callTool(name, args) {
  const res = await request('tools/call', { name, arguments: args }, 120000);
  if (res.error) return { ok: false, text: JSON.stringify(res.error) };
  const text = ((res.result && res.result.content) || [])
    .filter((c) => c.type === 'text')
    .map((c) => c.text)
    .join('\n');
  if (res.result && res.result.isError) return { ok: false, text };
  return { ok: true, text };
}

function cleanup() {
  try { child.kill('SIGTERM'); } catch {}
}

(async () => {
  const init = await request('initialize', {
    protocolVersion: '2024-11-05',
    capabilities: {},
    clientInfo: { name: 'minimax-mcp-smoke', version: '1.0.0' },
  });
  if (init.error) throw new Error(`initialize: ${JSON.stringify(init.error)}`);
  pass(`initialize (${(init.result.serverInfo || {}).name} ${(init.result.serverInfo || {}).version || ''})`.trim());

  child.stdin.write(JSON.stringify({ jsonrpc: '2.0', method: 'notifications/initialized', params: {} }) + '\n');

  const list = await request('tools/list', {});
  const tools = (list.result && list.result.tools) || [];
  if (tools.length === 0) throw new Error('tools/list returned no tools');
  pass(`tools/list (${tools.length} tools)`);

  const names = new Set(tools.map((t) => t.name));
  for (const required of ['list_capabilities', 'canvas_list_nodes', 'plan_write', 'generate_image']) {
    if (!names.has(required)) throw new Error(`expected tool missing: ${required}`);
  }
  pass('expected hub tools present (canvas, plan, generate)');

  const caps = await callTool('list_capabilities', {});
  if (!caps.ok) throw new Error(`list_capabilities: ${caps.text}`);
  const parsed = JSON.parse(caps.text);
  if (parsed.ok !== true) throw new Error(`list_capabilities returned ok!=true`);
  pass(`live read call works (${(parsed.modalities || []).length} modalities)`);

  if (!WRITE) {
    console.log('\nSKIP  write round-trip (--no-write)');
  } else {
    const projectRoot = fs.mkdtempSync(path.join(os.tmpdir(), 'minimax-mcp-'));
    const plan = {
      title: 'MCP Smoke Test',
      workflow: { path: 'smoke' },
      stage_outline: [{ id: 's1', order: 1, name: 'Smoke stage' }],
      stages: [
        {
          stage_id: 's1',
          order: 1,
          goal: 'Prove an external MCP client can create project state',
          work_items: [{ id: 'w1', title: 'Write plan over MCP' }],
        },
      ],
    };
    const w = await callTool('plan_write', { plan, plan_id: 'smoke-plan', projectRoot });
    if (!w.ok) throw new Error(`plan_write: ${w.text}`);
    const planFile = path.join(projectRoot, '.hilo/plan/smoke-plan.json');
    if (!fs.existsSync(planFile)) throw new Error(`plan file not created at ${planFile}`);
    const back = await callTool('plan_get_stage_status', { plan_id: 'smoke-plan', projectRoot });
    if (!back.ok) throw new Error(`plan_get_stage_status: ${back.text}`);
    pass('write round-trip (plan_write created .hilo/plan/smoke-plan.json and read it back)');
    fs.rmSync(projectRoot, { recursive: true, force: true });
  }

  console.log('\nRESULT: MCP server works.');
  cleanup();
  process.exit(process.exitCode || 0);
})().catch((err) => {
  fail(err.message, stderr);
  cleanup();
  process.exit(1);
});
