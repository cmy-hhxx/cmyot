import { memo } from "react";
import type { BotActivityItem, HomeAutomationItem, HomeHistoryItem, NeedsYouPayload } from "../types";
import NeedsYouCard from "./NeedsYouCard";

function clockText(ms?: number): string {
  if (!ms) return "";
  const date = new Date(ms);
  return `${String(date.getHours()).padStart(2, "0")}:${String(date.getMinutes()).padStart(2, "0")}`;
}

const ButlerHomeView = memo(function ButlerHomeView({
  needsYou,
  inProgress,
  history,
  automations,
  locale,
}: {
  needsYou: NeedsYouPayload[];
  inProgress: BotActivityItem[];
  history: HomeHistoryItem[];
  automations: HomeAutomationItem[];
  locale: "zh" | "en";
}) {
  return (
    <div className="bui-scroll flex-1 overflow-auto px-6 pt-6 pb-8">
      <div className="mx-auto flex max-w-[720px] flex-col gap-8">
        <p className="bf-lede">
          {locale === "zh" ? (
            <>
              今天 <b>{history.length}</b> 条汇报，<b>{needsYou.length}</b> 项等你拍板，<b>{inProgress.length}</b> 项在跑。
            </>
          ) : (
            <>
              <b>{history.length}</b> reports today, <b>{needsYou.length}</b> need you, <b>{inProgress.length}</b>{" "}
              running.
            </>
          )}
        </p>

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
              {inProgress.map((bot) => (
                <div className="bf-item" key={bot.id}>
                  <span className="bf-item-t">{bot.currentTaskTitle || bot.recentAction}</span>
                  <span className="bf-item-r">
                    <span className="bf-item-meta">{bot.botName}</span>
                  </span>
                </div>
              ))}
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
                {history.map((item) => (
                  <div className="bf-tl-row" key={item.id}>
                    <span className="bf-tl-when">{clockText(item.createdAtMs)}</span>
                    <span className="bf-tl-body">
                      {item.category} · {item.headline}
                    </span>
                  </div>
                ))}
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
              {automations.map((item) => (
                <div className="bf-item" key={item.id}>
                  <span className="bf-item-t">{item.title}</span>
                  <span className="bf-item-r">
                    <span className="bf-item-meta">
                      {item.when}
                      {item.isPaused ? (locale === "zh" ? " · 已暂停" : " · paused") : ""}
                    </span>
                    <span className="bf-item-meta">{item.botName}</span>
                  </span>
                </div>
              ))}
            </div>
          </section>
        )}
      </div>
    </div>
  );
});

export default ButlerHomeView;
