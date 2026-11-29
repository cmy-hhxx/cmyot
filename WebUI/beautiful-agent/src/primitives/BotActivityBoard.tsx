import { memo, useMemo } from "react";
import type {
  AutonomousDeliverable,
  BoardFilter,
  BoardTimelineEvent,
  BotActivityItem,
} from "../types";

type BotActivityBoardProps = {
  items: BotActivityItem[];
  timeline: BoardTimelineEvent[];
  filter: BoardFilter;
  locale: "zh" | "en";
  onChangeFilter: (filter: BoardFilter) => void;
  onOpenDirectChat: (botID: string) => void;
  onOpenDeliverable: (deliverable: AutonomousDeliverable) => void;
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

function BoardAvatar({
  name,
  avatarURL,
  accentHex,
  sizeClass = "size-9",
  roundedClass = "rounded-[9px]",
}: {
  name: string;
  avatarURL?: string | null;
  accentHex: string;
  sizeClass?: string;
  roundedClass?: string;
}) {
  return (
    <span
      className={`flex ${sizeClass} shrink-0 items-center justify-center overflow-hidden ${roundedClass} border border-line bg-inset`}
      style={!avatarURL ? { backgroundColor: `${accentHex}20`, color: accentHex } : undefined}
    >
      {avatarURL ? (
        <img src={avatarURL} alt={name} className="size-full object-cover" />
      ) : (
        <span className="text-[12.5px] font-semibold">{name.slice(0, 1)}</span>
      )}
    </span>
  );
}

const BoardSummaryHeader = memo(function BoardSummaryHeader({
  items,
  filter,
  locale,
  onChangeFilter,
}: {
  items: BotActivityItem[];
  filter: BoardFilter;
  locale: "zh" | "en";
  onChangeFilter: (filter: BoardFilter) => void;
}) {
  const stats = useMemo(() => {
    let working = 0;
    let active = 0;
    let standby = 0;
    let todayTasks = 0;
    for (const item of items) {
      if (item.status === "working") working += 1;
      else if (item.status === "active") active += 1;
      else standby += 1;
      todayTasks += item.todayTaskCount ?? 0;
    }
    const total = Math.max(1, items.length);
    return { working, active, standby, todayTasks, total };
  }, [items]);

  const pills: Array<{ key: BoardFilter; label: string; count: number; dotClass: string }> = [
    { key: "all", label: locale === "zh" ? "全部" : "All", count: items.length, dotClass: "bg-ink-3" },
    { key: "working", label: locale === "zh" ? "进行中" : "Working", count: stats.working, dotClass: "bg-accent" },
    { key: "active", label: locale === "zh" ? "今日活跃" : "Active", count: stats.active, dotClass: "bg-green" },
    { key: "standby", label: locale === "zh" ? "待命" : "Standby", count: stats.standby, dotClass: "bg-line-strong" },
  ];

  const workingPct = (stats.working / stats.total) * 100;
  const activePct = (stats.active / stats.total) * 100;
  const standbyPct = Math.max(0, 100 - workingPct - activePct);

  return (
    <div className="flex flex-col gap-2.5 rounded-[12px] border border-line bg-surface p-3.5 shadow-hairline">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <div className="flex flex-wrap items-center gap-1.5">
          {pills.map((pill) => {
            const selected = filter === pill.key;
            return (
              <button
                key={pill.key}
                type="button"
                onClick={() => onChangeFilter(pill.key)}
                className={`flex h-7 items-center gap-1.5 rounded-[7px] px-2.5 text-[12px] font-medium transition-colors ${
                  selected
                    ? "bg-hover-2 text-ink shadow-hairline"
                    : "bg-inset text-ink-2 hover:bg-hover hover:text-ink"
                }`}
              >
                <span className={`size-1.5 rounded-full ${pill.dotClass}`} />
                <span>{pill.label}</span>
                <span className="tabular-nums text-ink-3">{pill.count}</span>
              </button>
            );
          })}
        </div>

        <span className="text-[12px] tabular-nums text-ink-3">
          {locale === "zh" ? `今日任务 ${stats.todayTasks}` : `${stats.todayTasks} tasks today`}
        </span>
      </div>

      {/* Status distribution bar */}
      <div className="flex h-1.5 w-full overflow-hidden rounded-full bg-inset">
        {workingPct > 0 && (
          <div className="h-full bg-accent transition-all duration-300" style={{ width: `${workingPct}%` }} />
        )}
        {activePct > 0 && (
          <div className="h-full bg-green transition-all duration-300" style={{ width: `${activePct}%` }} />
        )}
        {standbyPct > 0 && (
          <div className="h-full bg-line-strong transition-all duration-300" style={{ width: `${standbyPct}%` }} />
        )}
      </div>
    </div>
  );
});

const ActiveBotCard = memo(function ActiveBotCard({
  item,
  locale,
  onOpenDirectChat,
  onOpenDeliverable,
}: {
  item: BotActivityItem;
  locale: "zh" | "en";
  onOpenDirectChat: (botID: string) => void;
  onOpenDeliverable: (deliverable: AutonomousDeliverable) => void;
}) {
  const isWorking = item.status === "working";
  const timeText = formatTime(item.updatedAtMs, locale);
  const taskTitle = item.currentTaskTitle?.trim();
  const distinctSummary =
    item.currentTaskSummary && item.currentTaskSummary !== taskTitle && item.currentTaskSummary !== item.roleLabel
      ? item.currentTaskSummary
      : item.lastChatPreview && item.lastChatPreview !== taskTitle
        ? item.lastChatPreview
        : null;

  return (
    <div className="flex items-start gap-3 rounded-[12px] border border-line bg-surface p-3.5 shadow-hairline transition-colors hover:border-line-strong">
      <div className="relative">
        <BoardAvatar name={item.botName} avatarURL={item.botAvatarURL} accentHex={item.botAccentHex} />
        <span
          className={`absolute -bottom-0.5 -right-0.5 size-2.5 rounded-full ring-2 ring-surface ${
            isWorking ? "bg-accent" : "bg-green"
          }`}
        />
      </div>

      <div className="min-w-0 flex-1">
        <div className="flex items-center justify-between gap-2">
          <div className="flex min-w-0 items-center gap-2">
            <span className="truncate text-[13.5px] font-semibold text-ink">{item.botName}</span>
            {item.roleLabel && (
              <span className="truncate text-[12px] text-ink-3">{item.roleLabel}</span>
            )}
          </div>
          <div className="flex shrink-0 items-center gap-2">
            {timeText && <span className="text-[11.5px] tabular-nums text-ink-3">{timeText}</span>}
            <button
              type="button"
              onClick={() => onOpenDirectChat(item.botID)}
              className="flex h-6.5 items-center rounded-[6px] bg-inset px-2 text-[11.5px] font-medium text-ink transition-colors hover:bg-hover-2"
            >
              {locale === "zh" ? "发消息" : "Chat"}
            </button>
          </div>
        </div>

        {taskTitle && (
          <div className="mt-1.5 flex items-center gap-1.5">
            <span
              className={`rounded-[5px] px-1.5 py-0.5 text-[11px] font-medium ${
                isWorking ? "bg-accent-tint text-accent-ink" : "bg-inset text-ink-2"
              }`}
            >
              {isWorking ? (locale === "zh" ? "进行中" : "Live") : locale === "zh" ? "最近" : "Done"}
            </span>
            <span className="truncate text-[12.5px] font-medium text-ink">{taskTitle}</span>
          </div>
        )}

        {distinctSummary && (
          <p className="mt-1 line-clamp-2 text-[12px] leading-relaxed text-ink-2">{distinctSummary}</p>
        )}

        {item.deliverableTitle && item.deliverableKind && item.deliverableTargetID && (
          <button
            type="button"
            onClick={() =>
              onOpenDeliverable({
                id: item.id,
                kind: item.deliverableKind || "document",
                targetID: item.deliverableTargetID || "",
                title: item.deliverableTitle || "",
              })
            }
            className="mt-2 inline-flex max-w-full items-center gap-1 rounded-[6px] bg-inset px-2 py-1 text-[11.5px] font-medium text-ink-2 transition-colors hover:bg-hover-2 hover:text-ink"
          >
            <span className="truncate">{item.deliverableTitle}</span>
            <span className="shrink-0 text-ink-3">→</span>
          </button>
        )}
      </div>
    </div>
  );
});

const TimelineRow = memo(function TimelineRow({
  event,
  locale,
  isLast,
  onOpenDirectChat,
  onOpenDeliverable,
}: {
  event: BoardTimelineEvent;
  locale: "zh" | "en";
  isLast: boolean;
  onOpenDirectChat: (botID: string) => void;
  onOpenDeliverable: (deliverable: AutonomousDeliverable) => void;
}) {
  const timeText = formatTime(event.timestampMs, locale);
  return (
    <div className="flex items-stretch gap-3">
      <span className="w-9 shrink-0 pt-1 text-right text-[11.5px] tabular-nums text-ink-3">
        {timeText}
      </span>

      <div className="flex flex-col items-center">
        <span
          className={`mt-1.5 size-2 shrink-0 rounded-full ${
            event.status === "running"
              ? "bg-accent"
              : event.status === "error"
                ? "bg-red"
                : "bg-green"
          }`}
        />
        {!isLast && <span className="mt-1 w-px flex-1 bg-line" />}
      </div>

      <div className={`min-w-0 flex-1 ${isLast ? "pb-0" : "pb-3.5"}`}>
        <div className="flex flex-wrap items-center gap-1.5">
          <button
            type="button"
            onClick={() => onOpenDirectChat(event.botID)}
            className="inline-flex items-center gap-1.5 text-[12.5px] font-semibold text-ink hover:underline"
          >
            <BoardAvatar
              name={event.botName}
              avatarURL={event.botAvatarURL}
              accentHex={event.botAccentHex}
              sizeClass="size-4.5"
              roundedClass="rounded-[4px]"
            />
            <span>{event.botName}</span>
          </button>
          <span className="text-[12.5px] font-medium text-ink-2">{event.title}</span>
        </div>

        {event.detail && (
          <p className="mt-0.5 line-clamp-2 text-[12px] leading-relaxed text-ink-3">{event.detail}</p>
        )}

        {event.deliverableTitle && event.deliverableKind && event.deliverableTargetID && (
          <button
            type="button"
            onClick={() =>
              onOpenDeliverable({
                id: event.id,
                kind: event.deliverableKind || "document",
                targetID: event.deliverableTargetID || "",
                title: event.deliverableTitle || "",
              })
            }
            className="mt-1.5 inline-flex max-w-full items-center gap-1 rounded-[6px] bg-inset px-2 py-0.5 text-[11.5px] font-medium text-ink-2 transition-colors hover:bg-hover-2 hover:text-ink"
          >
            <span className="truncate">{event.deliverableTitle}</span>
            <span className="shrink-0 text-ink-3">→</span>
          </button>
        )}
      </div>
    </div>
  );
});

const StandbyBotChip = memo(function StandbyBotChip({
  item,
  onOpenDirectChat,
}: {
  item: BotActivityItem;
  onOpenDirectChat: (botID: string) => void;
}) {
  return (
    <button
      type="button"
      onClick={() => onOpenDirectChat(item.botID)}
      className="flex items-center gap-2 rounded-[9px] border border-line bg-surface px-2.5 py-2 text-left transition-colors hover:border-line-strong hover:bg-hover"
    >
      <BoardAvatar
        name={item.botName}
        avatarURL={item.botAvatarURL}
        accentHex={item.botAccentHex}
        sizeClass="size-6.5"
        roundedClass="rounded-[6px]"
      />
      <div className="min-w-0 flex-1">
        <div className="truncate text-[12.5px] font-medium text-ink">{item.botName}</div>
        {item.roleLabel && (
          <div className="truncate text-[11.5px] text-ink-3">{item.roleLabel}</div>
        )}
      </div>
    </button>
  );
});

const BotActivityBoard = memo(function BotActivityBoard({
  items,
  timeline,
  filter,
  locale,
  onChangeFilter,
  onOpenDirectChat,
  onOpenDeliverable,
}: BotActivityBoardProps) {
  const { activeItems, standbyItems } = useMemo(() => {
    const workingOrActive: BotActivityItem[] = [];
    const standby: BotActivityItem[] = [];
    for (const item of items) {
      if (item.status === "working") {
        if (filter === "all" || filter === "working") workingOrActive.push(item);
      } else if (item.status === "active") {
        if (filter === "all" || filter === "active") workingOrActive.push(item);
      } else {
        if (filter === "all" || filter === "standby") standby.push(item);
      }
    }
    workingOrActive.sort((a, b) => {
      if ((a.status === "working") !== (b.status === "working")) {
        return a.status === "working" ? -1 : 1;
      }
      return (b.updatedAtMs ?? 0) - (a.updatedAtMs ?? 0);
    });
    return { activeItems: workingOrActive, standbyItems: standby };
  }, [items, filter]);

  const showActiveSection = filter !== "standby";
  const showTimelineSection = filter === "all" && timeline.length > 0;
  const showStandbySection = (filter === "all" || filter === "standby") && standbyItems.length > 0;

  return (
    <div className="bui-scroll min-h-0 flex-1 overflow-y-auto px-5 py-5">
      <div className="mx-auto flex w-full max-w-[820px] flex-col gap-5">
        <BoardSummaryHeader
          items={items}
          filter={filter}
          locale={locale}
          onChangeFilter={onChangeFilter}
        />

        {showActiveSection && (
          <section className="flex flex-col gap-2.5">
            <h2 className="text-[12px] font-semibold text-ink-3">
              {locale === "zh" ? "当前工作与今日动态" : "Active Work"}
            </h2>
            {activeItems.length === 0 ? (
              <div className="rounded-[10px] border border-line bg-surface px-4 py-3 text-[12.5px] text-ink-3">
                {locale === "zh" ? "暂无进行中或今日活跃任务" : "No active tasks right now"}
              </div>
            ) : (
              <div className="flex flex-col gap-2.5">
                {activeItems.map((item) => (
                  <ActiveBotCard
                    key={item.id}
                    item={item}
                    locale={locale}
                    onOpenDirectChat={onOpenDirectChat}
                    onOpenDeliverable={onOpenDeliverable}
                  />
                ))}
              </div>
            )}
          </section>
        )}

        {showTimelineSection && (
          <section className="flex flex-col gap-2.5">
            <h2 className="text-[12px] font-semibold text-ink-3">
              {locale === "zh" ? "团队动态时间线" : "Recent Timeline"}
            </h2>
            <div className="rounded-[12px] border border-line bg-surface p-4 shadow-hairline">
              {timeline.map((event, idx) => (
                <TimelineRow
                  key={event.id}
                  event={event}
                  locale={locale}
                  isLast={idx === timeline.length - 1}
                  onOpenDirectChat={onOpenDirectChat}
                  onOpenDeliverable={onOpenDeliverable}
                />
              ))}
            </div>
          </section>
        )}

        {showStandbySection && (
          <section className="flex flex-col gap-2.5">
            <h2 className="text-[12px] font-semibold text-ink-3">
              {locale === "zh" ? "待命成员" : "Standby"}
            </h2>
            <div className="grid grid-cols-2 gap-2 sm:grid-cols-3">
              {standbyItems.map((item) => (
                <StandbyBotChip
                  key={item.id}
                  item={item}
                  onOpenDirectChat={onOpenDirectChat}
                />
              ))}
            </div>
          </section>
        )}
      </div>
    </div>
  );
});

export default BotActivityBoard;
