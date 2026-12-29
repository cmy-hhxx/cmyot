import { useCallback, useState, type ReactNode } from "react";
import { copyTextWithFallback } from "../bridge";
import Icon from "./Icon";

/* ─────────────────────────────────────────────────────────
 * CODE BLOCK (beautifului.dev)
 * Line-numbered card with syntax coloring, Copy, and Insert-to-Editor.
 * ───────────────────────────────────────────────────────── */

const KEYWORDS = new Set([
  "import", "from", "export", "default", "async", "function", "const", "let", "var",
  "await", "return", "if", "else", "for", "while", "new", "throw", "try", "catch",
  "null", "true", "false", "undefined", "func", "struct", "class", "enum", "protocol",
  "guard", "switch", "case", "def", "class", "in", "not", "and", "or", "None", "True", "False",
]);

const TOKEN =
  /("(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|`[^`]*`|\b\d+(?:\.\d+)?\b|\b(?:import|from|export|default|async|function|const|let|var|await|return|if|else|for|while|new|throw|try|catch|null|true|false|undefined|func|struct|class|enum|protocol|guard|switch|case|def|in|not|and|or|None|True|False)\b|[A-Za-z_$][\w$]*(?=\s*\())/g;

function highlight(text: string): ReactNode[] {
  const nodes: ReactNode[] = [];
  let last = 0;
  let k = 0;
  for (const m of text.matchAll(TOKEN)) {
    const idx = m.index ?? 0;
    const t = m[0];
    if (idx > last) nodes.push(<span key={k++}>{text.slice(last, idx)}</span>);
    let color: string;
    let weight: number | undefined;
    if (/^["'`]/.test(t) || /^\d/.test(t)) color = "var(--orange)";
    else if (KEYWORDS.has(t)) color = "var(--accent-ink)";
    else {
      color = "var(--ink)";
      weight = 500;
    }
    nodes.push(
      <span key={k++} style={{ color, fontWeight: weight }}>
        {t}
      </span>,
    );
    last = idx + t.length;
  }
  if (last < text.length) nodes.push(<span key={k++}>{text.slice(last)}</span>);
  return nodes;
}

export default function CodeBlock({
  code,
  language = "",
  locale = "zh",
  onInsert,
}: {
  code: string;
  language?: string;
  locale?: "zh" | "en";
  onInsert?: (code: string) => void;
}) {
  const [copied, setCopied] = useState(false);
  const lines = code.replace(/\r\n/g, "\n").split("\n");
  const title = language.trim() || "code";

  const handleCopy = useCallback(() => {
    copyTextWithFallback(code);
    setCopied(true);
    setTimeout(() => setCopied(false), 1500);
  }, [code]);

  return (
    <div className="my-2.5 w-full overflow-hidden rounded-card bg-surface shadow-card">
      <div className="flex h-9.5 items-center gap-2 border-b border-line px-3 text-[13px]">
        <span className="inline-flex min-w-0 items-center gap-1.5">
          <Icon name="code" size={14} className="text-ink-3" />
          <span className="truncate font-mono leading-none text-ink">{title}</span>
        </span>

        <div className="ml-auto flex items-center gap-1">
          {onInsert && (
            <button
              type="button"
              onClick={() => onInsert(code)}
              className="flex h-7 items-center gap-1 rounded-[6px] px-2 text-[12.5px] font-medium text-ink-3 transition-colors duration-100 hover:bg-hover hover:text-ink"
            >
              {locale === "zh" ? "插入" : "Insert"}
            </button>
          )}
          <button
            type="button"
            aria-label="Copy code"
            onClick={handleCopy}
            className={`flex h-7 items-center gap-1 rounded-[6px] px-2 text-[12.5px] font-medium transition-colors duration-100 hover:bg-hover ${
              copied ? "text-green" : "text-ink-3 hover:text-ink"
            }`}
          >
            {copied ? (
              <Icon name="check" size={12} />
            ) : (
              <Icon name="copy" size={12} />
            )}
            {copied ? (locale === "zh" ? "已复制" : "Copied") : locale === "zh" ? "复制" : "Copy"}
          </button>
        </div>
      </div>

      <div className="bui-scroll overflow-x-auto py-2.5 font-mono text-[13px] leading-[1.65] text-ink-2">
        <div className="relative min-w-fit">
          <span className="pointer-events-none absolute inset-y-0 left-8 w-px bg-line" />
          {lines.map((line, i) => (
            <div key={i} className="grid grid-cols-[32px_minmax(0,1fr)] items-start">
              <span className="select-none pr-1 text-center text-[12.5px] text-ink-3 tabular-nums">{i + 1}</span>
              <code className="pr-3 pl-2.5 whitespace-pre">{highlight(line)}</code>
            </div>
          ))}
        </div>
      </div>
    </div>
  );
}
