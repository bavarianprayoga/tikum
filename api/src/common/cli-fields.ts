/** Control characters, line separators and text direction overrides. */
const UNPRINTABLE = /[\p{Cc}\p{Zl}\p{Zp}\p{Bidi_Control}]/gu;

/**
 * `text` on one line, with every character that could move the cursor, start
 * a terminal escape sequence or reorder the line written as its code
 * (`\u001b`). Users write the names, details and messages of a report, and
 * the reviewer decides on what the terminal shows.
 */
function printable(text: string): string {
  return text.replace(
    UNPRINTABLE,
    (c) => `\\u${c.charCodeAt(0).toString(16).padStart(4, '0')}`,
  );
}

/** Aligned `label  value` lines, indented, for the output of `cli.ts`. */
export function fields(rows: [string, string | number | boolean][]): string {
  const width = Math.max(...rows.map(([label]) => label.length));
  return rows
    .map(([label, value]) => {
      const text = typeof value === 'boolean' ? (value ? 'yes' : 'no') : value;
      return `  ${label.padEnd(width)}  ${printable(String(text))}`;
    })
    .join('\n');
}
