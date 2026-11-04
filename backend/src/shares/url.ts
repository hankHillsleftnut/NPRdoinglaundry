/** Share saving validates syntax only; the brain fetches the page later. */
export function checkShareUrl(value: string): string | null {
  if (value.length > 2048 || value.includes('\u0000')) return null;
  try {
    const url = new URL(value);
    if (url.protocol !== 'http:' && url.protocol !== 'https:') return null;
    if (url.username || url.password || (url.port && url.port !== '80' && url.port !== '443')) return null;
    return url.href;
  } catch {
    return null;
  }
}
