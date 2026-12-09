/**
 * Cache of compiled `WebAssembly.Module` instances keyed by URL.
 * Only successfully compiled modules are cached, so cancelled or stalled
 * fetches remain abortable and subsequent retries start cleanly.
 */
const compiledModules = new Map<string, WebAssembly.Module>();

export async function loadWasmModule(
  url: string,
  signal?: AbortSignal,
): Promise<WebAssembly.Module> {
  const cached = compiledModules.get(url);
  if (cached) return cached;

  signal?.throwIfAborted();
  const response = await fetch(url, { signal });
  if (!response.ok) throw new Error(`fetch ${url}: ${response.status}`);
  const bytes = await response.arrayBuffer();
  signal?.throwIfAborted();
  const module = await WebAssembly.compile(bytes);
  if (!compiledModules.has(url)) compiledModules.set(url, module);
  return compiledModules.get(url)!;
}
