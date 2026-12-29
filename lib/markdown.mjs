// The preview's Markdown copy: the snapped code as a fenced code block.
//
// Pure ES module: no I/O, no Qt.

/**
 * `text` as a fenced block tagged with `language` (`null` for plain text).
 * The fence is one backtick longer than the longest run inside, so code
 * that contains fences of its own cannot close it early. The text itself
 * is never altered; it only gains a final newline if it has none, because
 * the closing fence needs its own line.
 */
export function toMarkdown({ text, language }) {
  const longestRun = (text.match(/`+/g) ?? []).reduce((longest, run) => Math.max(longest, run.length), 0);
  const fence = "`".repeat(Math.max(3, longestRun + 1));
  // A snap provider can supply any string as its language; only a plain
  // word may follow the fence.
  const tag = typeof language === "string" && /^[A-Za-z0-9_+#.-]+$/.test(language) ? language : "";
  return `${fence}${tag}\n${text}${text === "" || text.endsWith("\n") ? "" : "\n"}${fence}\n`;
}
