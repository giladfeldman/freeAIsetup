// A KV fake that can fail like the real one: throws on the Nth put (or on puts to a key matching a pattern), counts
// every operation and refuses past a limit (Workers: 1,000 KV operations per invocation), records the TTL of each put.
// Not a test file (no tests inside); node --test just loads it.
export function faultyKv({ failPutAt = [], failPutKey = null, opLimit = Infinity, writeLimit = Infinity } = {}) {
  const m = new Map(); const ttl = new Map();
  const k = { m, ttl, puts: 0, ops: 0, putLog: [], failPutAt: new Set([].concat(failPutAt)), failPutKey, opLimit, writeLimit };
  const op = () => { if (++k.ops > k.opLimit) throw new Error("KV operation limit reached (too many KV operations in one invocation)"); };
  k.get = async (key) => { op(); return m.has(key) ? m.get(key) : null; };
  k.getWithMetadata = async (key) => { op(); return { value: m.has(key) ? m.get(key) : null, metadata: null }; };
  k.put = async (key, v, o = {}) => {
    op(); k.puts++; k.putLog.push(key);
    if (k.failPutAt.has(k.puts)) throw new Error(`KV put #${k.puts} failed`);
    if (k.failPutKey && k.failPutKey.test(key)) throw new Error(`KV put of ${key} failed`);
    if (k.puts > k.writeLimit) throw new Error("KV put failed: free plan limit of 1000 writes a day");
    m.set(key, v); ttl.set(key, o.expirationTtl);
  };
  k.list = async ({ prefix = "", cursor } = {}) => {
    op(); const all = [...m.keys()].filter((x) => x.startsWith(prefix)).sort();
    const from = cursor ? Number(cursor) : 0; const page = all.slice(from, from + 1000);
    const done = from + 1000 >= all.length;
    return { keys: page.map((name) => ({ name })), list_complete: done, cursor: done ? undefined : String(from + 1000) };
  };
  k.resetOps = () => { k.ops = 0; };
  return k;
}
