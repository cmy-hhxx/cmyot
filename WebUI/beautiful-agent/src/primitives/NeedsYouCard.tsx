import { memo, useState } from "react";
import { postToNative } from "../bridge";
import type { NeedsYouPayload } from "../types";

function clockText(ms?: number): string {
  if (!ms) return "";
  const date = new Date(ms);
  return `${String(date.getHours()).padStart(2, "0")}:${String(date.getMinutes()).padStart(2, "0")}`;
}

/** Who raised the question: a meeting bot on its own harness slot. Empty for the butler's own questions. */
function askerText(needsYou: NeedsYouPayload, locale: "zh" | "en"): string {
  const name = (needsYou.askerName ?? "").trim();
  const slot = typeof needsYou.askerSlot === "number" ? needsYou.askerSlot : null;
  const slotLabel = slot === null ? "" : `${locale === "zh" ? "槽位" : "slot"} ${slot}`;
  return [name, slotLabel].filter(Boolean).join(" · ");
}

const NeedsYouCard = memo(function NeedsYouCard({
  needsYou,
  locale,
}: {
  needsYou: NeedsYouPayload;
  locale: "zh" | "en";
}) {
  const [freeOpen, setFreeOpen] = useState(false);
  const [draft, setDraft] = useState("");

  const status = needsYou.status ?? "pending";
  const isPending = status === "pending";
  const options = needsYou.options ?? [];
  const time = clockText(needsYou.createdAtMs);
  const asker = askerText(needsYou, locale);

  const send = (value: string | null, cancelled = false) => {
    postToNative("needsYouAnswer", {
      requestId: needsYou.requestID,
      value: value ?? "",
      cancelled,
    });
  };

  const submitDraft = () => {
    const trimmed = draft.trim();
    if (!trimmed) return;
    send(trimmed);
  };

  return (
    <div className="bui-briefing">
      <div className="bf-card">
        <div className="bf-head">
          <span className="bf-pip is-ask" />
          <span className="bf-cat">{locale === "zh" ? "需要你拍板" : "Needs you"}</span>
          {asker && <span className="bf-ask-by">{asker}</span>}
          {time && <span className="bf-time">{time}</span>}
        </div>

        <p className="bf-ask-q">{needsYou.question}</p>
        {needsYou.message && <p className="bf-body">{needsYou.message}</p>}

        {isPending && !freeOpen && (
          <div className="bf-acts">
            {options.map((option, idx) => (
              <button
                key={option}
                type="button"
                className={`bf-btn${idx === 0 ? " is-primary" : " is-secondary"}`}
                onClick={() => send(option)}
              >
                {option}
              </button>
            ))}
            <button type="button" className="bf-btn" onClick={() => setFreeOpen(true)}>
              {locale === "zh" ? "我自己写" : "Write my own"}
            </button>
            <button type="button" className="bf-btn" onClick={() => send(null, true)}>
              {locale === "zh" ? "跳过" : "Skip"}
            </button>
          </div>
        )}

        {isPending && freeOpen && (
          <div className="bf-ask-free">
            <input
              type="text"
              value={draft}
              autoFocus
              placeholder={needsYou.placeholder || (locale === "zh" ? "自己写一句" : "Your answer")}
              aria-label={locale === "zh" ? "自己写回复" : "Your answer"}
              onChange={(event) => setDraft(event.target.value)}
              onKeyDown={(event) => {
                if (event.key === "Enter") submitDraft();
              }}
            />
            <button type="button" className="bf-btn is-primary" onClick={submitDraft}>
              {locale === "zh" ? "发送" : "Send"}
            </button>
          </div>
        )}

        {status === "answered" && (
          <div className="bf-answered">
            <span>
              {locale === "zh" ? "你选了" : "You chose"} <b>{needsYou.answer}</b>
            </span>
          </div>
        )}

        {status === "cancelled" && (
          <div className="bf-status">{locale === "zh" ? "已跳过，总管按现有信息继续" : "Skipped"}</div>
        )}

        {status === "expired" && (
          <div className="bf-status">
            {locale === "zh" ? "这个问题已经失效（内核已重启）" : "This question expired"}
          </div>
        )}
      </div>
    </div>
  );
});

export default NeedsYouCard;
