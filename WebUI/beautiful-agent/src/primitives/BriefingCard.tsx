import { memo, useState } from "react";
import { postToNative } from "../bridge";
import type { BriefingAction, ButlerBriefing } from "../types";

const VISIBLE_CHECKS = 3;

const DONE_LABELS: Record<string, { zh: string; en: string }> = {
  follow: { zh: "已跟进", en: "Following" },
  later: { zh: "已延后", en: "Snoozed" },
  done: { zh: "已完成", en: "Done" },
  note: { zh: "已存", en: "Saved" },
  report: { zh: "已打开", en: "Opened" },
  board: { zh: "已打开", en: "Opened" },
  open: { zh: "已打开", en: "Opened" },
};

const STATUS_TEXT: Record<string, { zh: string; en: string; ok: boolean }> = {
  follow: { zh: "已交给总管跟进", en: "Handed to the butler", ok: true },
  later: { zh: "已延后，稍后再提", en: "Snoozed for later", ok: false },
  done: { zh: "已标记完成", en: "Marked done", ok: true },
  note: { zh: "已存为笔记", en: "Saved as note", ok: true },
  report: { zh: "已打开随记", en: "Journal opened", ok: false },
  board: { zh: "已打开看板", en: "Board opened", ok: false },
  open: { zh: "已打开文档", en: "Document opened", ok: false },
};

function clockText(ms?: number): string {
  if (!ms) return "";
  const date = new Date(ms);
  const hours = String(date.getHours()).padStart(2, "0");
  const minutes = String(date.getMinutes()).padStart(2, "0");
  return `${hours}:${minutes}`;
}

function pipKind(briefing: ButlerBriefing): "warn" | "good" | "" {
  if (briefing.urgency === "high") return "warn";
  if (briefing.category === "今日汇报" || briefing.category === "写作节奏" || briefing.category === "播客就绪") {
    return "good";
  }
  return "";
}

const BriefingCard = memo(function BriefingCard({
  messageId,
  briefing,
  locale,
  index = 0,
}: {
  messageId: string;
  briefing: ButlerBriefing;
  locale: "zh" | "en";
  index?: number;
}) {
  const [firedKinds, setFiredKinds] = useState<string[]>([]);
  const [expanded, setExpanded] = useState(false);

  const quotes = briefing.quotes ?? [];
  const checklist = briefing.checklist ?? [];
  const actions = briefing.actions ?? [];
  const progress = briefing.progress ?? null;
  const hasTitle = briefing.headline.trim().length > 0;
  const hasBody = briefing.body.trim().length > 0;
  const isCompact = quotes.length > 0 && !hasTitle && !hasBody;
  const visibleChecks = expanded ? checklist : checklist.slice(0, VISIBLE_CHECKS);

  const resolvedKind = briefing.resolution === "followed" ? "follow" : (briefing.resolution ?? null);
  const lastFired = firedKinds.length > 0 ? firedKinds[firedKinds.length - 1] : null;
  const statusKey = resolvedKind ?? lastFired;
  const status = statusKey ? STATUS_TEXT[statusKey] : undefined;
  const pip = pipKind(briefing);
  const time = clockText(briefing.createdAtMs);

  const fire = (action: BriefingAction) => {
    if (firedKinds.includes(action.kind)) return;
    postToNative("briefingAction", {
      action: {
        messageId,
        actionId: action.id,
        kind: action.kind,
        payload: action.payload ?? null,
        dedupKey: briefing.dedupKey ?? null,
        headline: briefing.headline,
        body: briefing.body,
        sourceTitle: briefing.sourceTitle ?? null,
        sourceDocumentId: briefing.sourceDocumentID ?? null,
      },
    });
    setFiredKinds((prev) => (prev.includes(action.kind) ? prev : [...prev, action.kind]));
  };

  return (
    <div className="bui-briefing">
      <div
        className={`bf-card${isCompact ? " is-compact" : ""}${pip ? ` is-${pip}` : ""}`}
        style={{ animationDelay: `${Math.min(index, 8) * 55}ms` }}
      >
        <div className="bf-head">
          {briefing.botAvatarURL && (
            <img className="bf-avatar" src={briefing.botAvatarURL} alt={briefing.botName ?? ""} />
          )}
          <span className={`bf-pip${pip ? ` is-${pip}` : ""}`} />
          <span className="bf-cat">{briefing.category}</span>
          {briefing.botName && <span className="bf-bot">{briefing.botName}</span>}
          {time && <span className="bf-time">{time}</span>}
        </div>

        {hasTitle && (
          <h3 className={`bf-title${resolvedKind === "done" ? " is-done" : ""}`} title={briefing.headline}>
            {briefing.headline}
          </h3>
        )}

        {hasBody && <p className="bf-body">{briefing.body}</p>}

        {quotes.length > 0 && (
          <div className="bf-quotes">
            {quotes.map((quote, idx) => (
              <div className="bf-quote" key={`${quote.symbol}-${idx}`}>
                <span className="sym" title={quote.name}>
                  {quote.name}
                </span>
                <span className="code">{quote.symbol}</span>
                <span className="px">{quote.price}</span>
                <span className={`chg ${quote.isUp ? "is-up" : "is-down"}`}>{quote.change}</span>
              </div>
            ))}
          </div>
        )}

        {progress && progress.total > 0 && (
          <div className="bf-progress">
            <div className="bf-bar">
              <i style={{ width: `${Math.round((progress.done / progress.total) * 100)}%` }} />
            </div>
            <span className="bf-count">
              {progress.done} / {progress.total}
            </span>
          </div>
        )}

        {visibleChecks.length > 0 && (
          <div className="bf-ticks">
            {visibleChecks.map((item, idx) => (
              <div className={`bf-tick${item.isDone ? "" : " is-open"}`} key={`${idx}-${item.text}`}>
                <span className={`mark ${item.isDone ? "is-ok" : "is-open"}`}>{item.isDone ? "✓" : "○"}</span>
                <span>{item.text}</span>
              </div>
            ))}
          </div>
        )}

        {checklist.length > VISIBLE_CHECKS && (
          <button type="button" className="bf-more" onClick={() => setExpanded((prev) => !prev)}>
            {expanded
              ? locale === "zh"
                ? "收起 ▴"
                : "Collapse ▴"
              : locale === "zh"
                ? "展开全部 ▾"
                : "Show all ▾"}
          </button>
        )}

        {briefing.sourceTitle &&
          (briefing.sourceDocumentID ? (
            <button
              type="button"
              className="bf-src"
              onClick={() =>
                fire({ id: "open", title: "", kind: "open", payload: briefing.sourceDocumentID ?? null })
              }
            >
              {briefing.sourceTitle}
            </button>
          ) : (
            <span className="bf-src is-static">{briefing.sourceTitle}</span>
          ))}

        {briefing.suggestion && <p className="bf-suggest">{briefing.suggestion}</p>}

        {actions.length > 0 && (
          <div className="bf-acts">
            {actions.map((action, actionIdx) => {
              const fired = firedKinds.includes(action.kind) || resolvedKind === action.kind;
              const doneLabel = DONE_LABELS[action.kind];
              const isPrimaryOffer = !fired && actionIdx === 0 && (action.kind === "follow" || action.kind === "report");
              return (
                <button
                  key={action.id}
                  type="button"
                  className={`bf-btn${isPrimaryOffer ? " is-secondary" : ""}`}
                  disabled={fired && action.kind !== "done"}
                  onClick={() => fire(action)}
                >
                  {fired && doneLabel
                    ? doneLabel[locale]
                    : action.assignee
                      ? `${action.title} · ${action.assignee}`
                      : action.title}
                </button>
              );
            })}
          </div>
        )}

        {status && <div className={`bf-status${status.ok ? " is-ok" : ""}`}>{status[locale]}</div>}
      </div>
    </div>
  );
});

export default BriefingCard;
