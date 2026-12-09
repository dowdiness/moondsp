/**
 * Single-flight cache for compiled WebAssembly modules keyed by URL.
 * Failed loads are evicted so callers can retry, while cancelling one caller's
 * startup does not disturb an in-flight compile shared with another consumer.
 */
const compiledModules = new Map<string, Promise<WebAssembly.Module>>();

export function loadWasmModule(url: string): Promise<WebAssembly.Module> {
  const existing = compiledModules.get(url);
  if (existing) return existing;

  const pending = fetch(url)
    .then(response => {
      if (!response.ok) throw new Error(`fetch ${url}: ${response.status}`);
      return response.arrayBuffer();
    })
    .then(bytes => WebAssembly.compile(bytes))
    .catch(error => {
      compiledModules.delete(url);
      throw error;
    });

  compiledModules.set(url, pending);
  return pending;
}
