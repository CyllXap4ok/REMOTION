// Dumps the Flutter widget tree of the running app through the Dart VM service.
// Usage: node vmdump.js ws://127.0.0.1:<port>/<token>/ws [method]
const url = process.argv[2];
const method = process.argv[3] || 'ext.flutter.debugDumpApp';
const ws = new WebSocket(url);
let isolateId = null;
ws.onopen = () => ws.send(JSON.stringify({ jsonrpc: '2.0', id: 1, method: 'getVM' }));
ws.onmessage = (ev) => {
  const m = JSON.parse(ev.data);
  if (m.id === 1 && m.result && m.result.isolates && m.result.isolates.length) {
    isolateId = m.result.isolates[0].id;
    ws.send(JSON.stringify({ jsonrpc: '2.0', id: 2, method, params: { isolateId } }));
  } else if (m.id === 2) {
    const data = m.result && (m.result.data !== undefined ? m.result.data : m.result);
    console.log(typeof data === 'string' ? data : JSON.stringify(m, null, 2));
    ws.close();
    process.exit(0);
  }
};
ws.onerror = (e) => { console.error('WS error', e.message || e); process.exit(1); };
setTimeout(() => { console.error('timeout'); process.exit(2); }, 10000);