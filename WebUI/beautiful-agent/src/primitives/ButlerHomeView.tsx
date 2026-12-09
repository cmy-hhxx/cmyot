import { memo } from "react";
import type {
  BotActivityItem,
  ContactSummary,
  HomeAutomationItem,
  HomeHistoryItem,
  HomeStats,
  NeedsYouPayload,
} from "../types";
import { ContactAvatar } from "./IMSidebar";
import NeedsYouCard from "./NeedsYouCard";

function clockText(ms?: number): string {
  if (!ms) return "";
  const date = new Date(ms);
  return `${String(date.getHours()).padStart(2, "0")}:${String(date.getMinutes()).padStart(2, "0")}`;
}

function dayBucket(ms: number): "today" | "yesterday" | "earlier" {
  const now = new Date();
  const start = new Date(now.getFullYear(), now.getMonth(), now.getDate()).getTime();
  if (ms >= start) return "today";
  if (ms >= start - 24 * 3600 * 1000) return "yesterday";
  return "earlier";
}

function automationState(item: HomeAutomationItem, locale: "zh" | "en"): string {
  if (item.isPaused) return locale === "zh" ? "已暂停" : "Paused";
  if (item.runCount === 0) return locale === "zh" ? "待接入" : "Idle";
  return locale === "zh" ? "运行中" : "Running";
}

const ButlerHomeView = memo(function ButlerHomeView({
  needsYou,
  inProgress,
  history,
  automations,
  contacts = [],
  stats,
  locale,
}: {
  needsYou: NeedsYouPayload[];
  inProgress: BotActivityItem[];
  history: HomeHistoryItem[];
  automations: HomeAutomationItem[];
  contacts?: ContactSummary[];
  stats?: HomeStats;
  locale: "zh" | "en";
}) {
  const reportsToday = stats?.todayReports ?? history.length;
  const needCount = stats?.needsYou ?? needsYou.length;
  const runningCount = stats?.inProgress ?? inProgress.length;
  const weekCompleted = stats?.weekCompleted ?? 0;
  const hasAnySection =
    needsYou.length > 0 || inProgress.length > 0 || history.length > 0 || automations.length > 0;

  return (
    <div className="bui-scroll flex-1 overflow-auto px-6 pt-6 pb-8">
      <div className="bui-briefing mx-auto flex max-w-[680px] flex-col gap-7">
        <p className="bf-lede">
          {locale === "zh" ? (
            <>
              今天 <b>{reportsToday}</b> 条汇报，<b>{needCount}</b> 项等你拍板，<b>{runningCount}</b> 项在跑，本周已完成 <b>{weekCompleted}</b> 项。
            </>
          ) : (
            <>
              <b>{reportsToday}</b> reports today, <b>{needCount}</b> need you, <b>{runningCount}</b> running, <b>{weekCompleted}</b> done this week.
            </>
          )}
        </p>

        {stats && (
          <div className="bf-stats">
            {[
              { label: locale === "zh" ? "需要你" : "Needs you", value: stats.needsYou, tone: "warn" },
              { label: locale === "zh" ? "进行中" : "In progress", value: stats.inProgress, tone: "run" },
              { label: locale === "zh" ? "今天汇报" : "Reports today", value: stats.todayReports, tone: "" },
              { label: locale === "zh" ? "本周完成" : "Done this week", value: stats.weekCompleted, tone: "good" },
            ].map((block) => (
              <div className={`bf-stat${block.tone ? ` is-${block.tone}` : ""}`} key={block.label}>
                <span className="bf-stat-n">{block.value}</span>
                <span className="bf-stat-l">{block.label}</span>
              </div>
            ))}
          </div>
        )}

        {!hasAnySection && (
          <div className="bf-card">
            <span className="text-[14px] font-medium text-ink">
              {locale === "zh" ? "暂无待处理事项" : "All clear"}
            </span>
          </div>
        )}

        {needsYou.length > 0 && (
          <section className="flex flex-col gap-3">
            <div className="bf-sec-head">
              <h2>{locale === "zh" ? "需要你" : "Needs you"}</h2>
              <span className="bf-sec-n">{needsYou.length}</span>
            </div>
            {needsYou.map((item) => (
              <NeedsYouCard key={item.requestID} needsYou={item} locale={locale} />
            ))}
          </section>
        )}

        {inProgress.length > 0 && (
          <section className="flex flex-col gap-3">
            <div className="bf-sec-head">
              <h2>{locale === "zh" ? "进行中" : "In progress"}</h2>
              <span className="bf-sec-n">{inProgress.length}</span>
            </div>
            <div className="bf-card is-list">
              {inProgress.map((bot) => {
                const contact = contacts.find((c) => c.id === bot.botID);
                return (
                  <div className="bf-item" key={bot.id}>
                    <ContactAvatar
                      name={bot.botName}
                      avatarURL={bot.botAvatarURL || contact?.avatarURL}
                      accentHex={contact?.accentHex}
                      sizeClass="size-7"
                      roundedClass="rounded-[8px]"
                    />
                    <span className="bf-item-t">{bot.currentTaskTitle || bot.recentAction}</span>
                    <span className="bf-item-r">
                      <span className="bf-chip is-on">
                        <span className="bf-chip-dot" />
                        {locale === "zh" ? "运行中" : "Running"}
                      </span>
                      <span className="bf-item-meta">{bot.botName}</span>
                    </span>
                  </div>
                );
              })}
            </div>
          </section>
        )}

        {history.length > 0 && (
          <section className="flex flex-col gap-3">
            <div className="bf-sec-head">
              <h2>{locale === "zh" ? "历史汇报" : "History"}</h2>
              <span className="bf-sec-n">{history.length}</span>
            </div>
            <div className="bf-card is-list">
              <div className="bf-tl">
                {(["today", "yesterday", "earlier"] as const).map((bucket) => {
                  const rows = history.filter((item) => dayBucket(item.createdAtMs) === bucket);
                  if (rows.length === 0) return null;
                  const label =
                    bucket === "today"
                      ? locale === "zh"
                        ? "今天"
                        : "Today"
                      : bucket === "yesterday"
                        ? locale === "zh"
                          ? "昨天"
                          : "Yesterday"
                        : locale === "zh"
                          ? "更早"
                          : "Earlier";
                  return (
                    <div className="bf-tl-group" key={bucket}>
                      <span className="bf-tl-day">{label}</span>
                      {rows.map((item) => (
                        <div className="bf-tl-row" key={item.id}>
                          <span className="bf-tl-when">{clockText(item.createdAtMs)}</span>
                          <span className="bf-tl-body">
                            {item.category} · {item.headline}
                          </span>
                        </div>
                      ))}
                    </div>
                  );
                })}
              </div>
            </div>
          </section>
        )}

        {automations.length > 0 && (
          <section className="flex flex-col gap-3">
            <div className="bf-sec-head">
              <h2>{locale === "zh" ? "自动化" : "Automations"}</h2>
              <span className="bf-sec-n">{automations.length}</span>
            </div>
            <div className="bf-card is-list">
              {automations.map((item) => {
                const contact = contacts.find((c) => c.id === item.botID);
                return (
                  <div className="bf-item" key={item.id}>
                    <ContactAvatar
                      name={item.botName}
                      avatarURL={contact?.avatarURL}
                      accentHex={contact?.accentHex}
                      sizeClass="size-7"
                      roundedClass="rounded-[8px]"
                    />
                    <span className="bf-item-t">{item.title}</span>
                    <span className="bf-item-r">
                      <span className="bf-item-meta">{item.when}</span>
                      <span
                        className={`bf-chip${item.isPaused ? " is-off" : item.runCount === 0 ? " is-pending" : " is-on"}`}
                      >
                        <span className="bf-chip-dot" />
                        {automationState(item, locale)}
                      </span>
                    </span>
                  </div>
                );
              })}
            </div>
          </section>
        )}
      </div>
    </div>
  );
});

export default ButlerHomeView;
