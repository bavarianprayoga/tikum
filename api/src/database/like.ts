/** `q` inside a `LIKE` pattern: `%`, `_` and `\` match themselves. */
export function escapeLike(q: string): string {
  return q.replace(/[\\%_]/g, '\\$&');
}
