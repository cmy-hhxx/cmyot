import { memo } from "react";
import type { BotActivityItem } from "../types";

type BotActivityBoardProps = {
  items: BotActivityItem[];
  locale: "zh" | "en";
  onOpenDirectChat: (botID: string) => void;
};

function formatTime(ms?: number | null, locale: "zh" | "en" = "zh"): string {
  if (!ms || ms <= 0) return "";
  const diffMin = Math.max(0, Math.floor((Date.now() - ms) / 60_000));
  if (diffMin < 1) return locale === "zh" ? "刚刚" : "now";
  if (diffMin < 60) return `${diffMin}m`;
  const diffHour = Math.floor(diffMin / 60);
  if (diffHour < 24) return `${diffHour}h`;
  return `${Math.floor(diffHour / 24)}d`;
}

const BotActivityBoard = memo(function BotActivityBoard({
  items,
  locale,
  onOpenDirectChat,
}: BotActivityBoardProps) {
  return (
    <div className="bui-scroll min-h-0 flex-1 overflow-y-auto px-5 py-5">
      <div className="mx-auto grid w-full max-w-[820px] grid-cols-1 gap-3 sm:grid-cols-2">
        {items.map((item) => {
          const timeText = formatTime(item.updatedAtMs, locale);
          return (
            <div
              key={item.id}
              className="flex flex-col gap-2.5 rounded-[12px] border border-line bg-surface p-3.5 shadow-hairline transition-colors hover:border-line-strong"
            >
              <div className="flex items-center gap-2.5">
                <span
                  className="flex size-9 shrink-0 items-center justify-center overflow-hidden rounded-[9px] border border-line bg-inset"
                  style={
                    !item.botAvatarURL
                      ? { backgroundColor: `${item.botAccentHex}20`, color: item.botAccentHex }
                      : undefined
                  }
                >
                  {item.botAvatarURL ? (
                    <img src={item.botAvatarURL} alt={item.botName} className="size-full object-cover" />
                  ) : (
                    <span className="text-[13px] font-semibold">{item.botName.slice(0, 1)}</span>
                  )}
                </span>

                <div className="min-w-0 flex-1">
                  <div className="flex items-center gap-1.5">
                    <span className="truncate text-[13.5px] font-semibold text-ink">{item.botName}</span>
                    {item.moodLabel && (
                      <span className="shrink-0 rounded-[5px] bg-inset px-1.5 py-0.5 text-[10.5px] font-medium text-ink-3">
                        {item.moodLabel}
                      </span>
                    )}
                  </div>
                  <div className="truncate text-[12px] text-ink-3">{item.roleLabel}</div>
                </div>

                <button
                  type="button"
                  onClick={() => onOpenDirectChat(item.botID)}
                  className="flex h-7 shrink-0 items-center rounded-[7px] bg-inset px-2.5 text-[12px] font-medium text-ink transition-colors hover:bg-hover-2"
                >
                  {locale === "zh" ? "发消息" : "Chat"}
                </button>
              </div>

              <div className="flex flex-col gap-1 border-t border-line pt-2.5">
                <div className="flex items-center justify-between gap-2">
                  <span className="truncate text-[12.5px] font-medium text-ink">{item.recentAction}</span>
                  {timeText && (
                    <span className="shrink-0 text-[11px] tabular-nums text-ink-3">{timeText}</span>
                  )}
                </div>
                <p className="line-clamp-2 text-[12px] leading-relaxed text-ink-2">
                  {item.recentDetail}
                </p>
              </div>

              <div className="flex items-center justify-between text-[11.5px] text-ink-3">
                <span className="tabular-nums">
                  {locale === "zh" ? `会话 ${item.sessionCount}` : `${item.sessionCount} chats`}
                </span>
                {item.reportedToButler && (
                  <span>{locale === "zh" ? "已汇报总管" : "Reported"}</span>
                )}
              </div>
            </div>
          );
        })}
      </div>
    </div>
  );
});

export default BotActivityBoard;
