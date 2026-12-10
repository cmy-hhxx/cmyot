import { memo, useCallback, useEffect, useMemo, useRef, useState } from "react";
import GlideMenu from "./GlideMenu";
import type {
  BoardFilter,
  BotActivityItem,
  ContactSummary,
  MeetingRoomSessionSummary,
  SessionSummary,
  SidebarTab,
} from "../types";

const COLLAPSED_GROUPS_STORAGE_KEY = "cot.sidebar.collapsedGroups.v1";

function loadCollapsedGroups(): Record<string, boolean> {
  try {
    const raw = window.localStorage.getItem(COLLAPSED_GROUPS_STORAGE_KEY);
    if (!raw) return {};
    const parsed = JSON.parse(raw);
    return parsed && typeof parsed === "object" ? parsed : {};
  } catch {
    return {};
  }
}

function saveCollapsedGroups(next: Record<string, boolean>) {
  try {
    window.localStorage.setItem(COLLAPSED_GROUPS_STORAGE_KEY, JSON.stringify(next));
  } catch {
    // Ignore storage quota errors
  }
}

function formatRelativeTime(timestampMs?: number | null, locale: "zh" | "en" = "zh"): string {
  if (!timestampMs || timestampMs <= 0) return "";
  const diffMin = Math.max(0, Math.floor((Date.now() - timestampMs) / 60_000));
  if (diffMin < 1) return locale === "zh" ? "刚刚" : "now";
  if (diffMin < 60) return `${diffMin}m`;
  const diffHour = Math.floor(diffMin / 60);
  if (diffHour < 24) return `${diffHour}h`;
  const diffDay = Math.floor(diffHour / 24);
  if (diffDay < 7) return `${diffDay}d`;
  const d = new Date(timestampMs);
  return `${d.getMonth() + 1}/${d.getDate()}`;
}

export function ContactAvatar({
  name,
  avatarURL,
  accentHex,
  sizeClass = "size-7",
  roundedClass = "rounded-[7px]",
}: {
  name: string;
  avatarURL?: string | null;
  accentHex?: string;
  sizeClass?: string;
  roundedClass?: string;
}) {
  const [imgFailed, setImgFailed] = useState(false);
  useEffect(() => {
    setImgFailed(false);
  }, [avatarURL]);

  return (
    <span
      className={`relative flex ${sizeClass} shrink-0 items-center justify-center overflow-hidden ${roundedClass} bg-surface shadow-hairline`}
      style={!avatarURL || imgFailed ? { backgroundColor: `${accentHex || "#6B7280"}1f`, color: accentHex || "var(--ink)" } : undefined}
    >
      {avatarURL && !imgFailed ? (
        <img
          src={avatarURL}
          alt={name}
          onError={() => setImgFailed(true)}
          className="size-full object-cover"
        />
      ) : (
        <span className="text-[12px] font-semibold">{name.slice(0, 1) || "B"}</span>
      )}
    </span>
  );
}

function GroupAvatarMosaic({
  participantIDs,
  contacts,
}: {
  participantIDs: string[];
  contacts: ContactSummary[];
}) {
  const members = participantIDs
    .slice(0, 4)
    .map((id) => contacts.find((c) => c.id === id))
    .filter((c): c is ContactSummary => Boolean(c));

  if (members.length === 0) {
    return (
      <span className="flex size-7 shrink-0 items-center justify-center rounded-[7px] bg-inset text-ink-2 shadow-hairline">
        <svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.9" strokeLinecap="round">
          <circle cx="9" cy="8.5" r="2.8" />
          <path d="M3.5 19a5.5 5.5 0 0 1 11 0" />
        </svg>
      </span>
    );
  }

  return (
    <span className="grid size-7 shrink-0 grid-cols-2 grid-rows-2 gap-[1.5px] overflow-hidden rounded-[7px] bg-inset p-[1.5px] shadow-hairline">
      {members.map((m) => (
        <span
          key={m.id}
          className="flex items-center justify-center overflow-hidden rounded-[2px] bg-surface"
          style={!m.avatarURL ? { backgroundColor: `${m.accentHex}24`, color: m.accentHex } : undefined}
        >
          {m.avatarURL ? (
            <img src={m.avatarURL} alt={m.name} className="size-full object-cover" />
          ) : (
            <span className="text-[10px] font-bold leading-none">{m.name.slice(0, 1)}</span>
          )}
        </span>
      ))}
    </span>
  );
}

const MessagesTabList = memo(function MessagesTabList({
  contacts,
  sessionsByBot,
  groups,
  activeBotID,
  activeSessionID,
  meetingRoomActive,
  meetingRoomIsConvening,
  activeMeetingSessionID,
  isHomeActive = false,
  homeNeedsYouCount = 0,
  locale,
  cleanQuery,
  collapsedGroupMap,
  expandedBots,
  confirmTargetID,
  onToggleGroupCollapsed,
  onToggleBotExpanded,
  onSetConfirmTargetID,
  onOpenHome,
  onOpenDirectChat,
  onSelectSession,
  onNewBotSession,
  onDeleteSession,
  onDeleteBotHistory,
  onNewGroup,
  onSelectMeetingSession,
  onTogglePinMeetingSession,
  onDissolveMeetingSession,
}: {
  contacts: ContactSummary[];
  sessionsByBot: Record<string, SessionSummary[]>;
  groups: MeetingRoomSessionSummary[];
  activeBotID: string;
  activeSessionID: string;
  meetingRoomActive: boolean;
  meetingRoomIsConvening: boolean;
  activeMeetingSessionID: string;
  isHomeActive?: boolean;
  homeNeedsYouCount?: number;
  locale: "zh" | "en";
  cleanQuery: string;
  collapsedGroupMap: Record<string, boolean>;
  expandedBots: Record<string, boolean>;
  confirmTargetID: string | null;
  onToggleGroupCollapsed: (key: string) => void;
  onToggleBotExpanded: (botID: string) => void;
  onSetConfirmTargetID: (id: string | null) => void;
  onOpenHome: () => void;
  onOpenDirectChat: (botID: string) => void;
  onSelectSession: (sessionID: string) => void;
  onNewBotSession: (botID: string) => void;
  onDeleteSession: (sessionID: string) => void;
  onDeleteBotHistory?: (botID: string) => void;
  onNewGroup: () => void;
  onSelectMeetingSession: (id: string) => void;
  onTogglePinMeetingSession?: (id: string) => void;
  onDissolveMeetingSession?: (id: string) => void;
}) {
  const chattedBots = useMemo(() => {
    const withChats = contacts.filter((c) => {
      const subs = sessionsByBot[c.id] ?? [];
      const hasContent = subs.some(
        (s) =>
          (s.messageCount ?? 0) > 0 ||
          (s.unreadCount ?? 0) > 0 ||
          Boolean(s.lastMessagePreview?.trim()),
      );
      const isSelectedNow = !isHomeActive && !meetingRoomActive && activeBotID === c.id && subs.length > 0;
      if (!hasContent && !isSelectedNow) return false;
      if (!cleanQuery) return true;
      const subMatches = subs.some(
        (s) =>
          s.title.toLowerCase().includes(cleanQuery) ||
          (s.lastMessagePreview ?? "").toLowerCase().includes(cleanQuery),
      );
      return (
        subMatches ||
        c.name.toLowerCase().includes(cleanQuery) ||
        c.nickname.toLowerCase().includes(cleanQuery) ||
        (c.lastMessagePreview ?? "").toLowerCase().includes(cleanQuery)
      );
    });

    return withChats.sort((a, b) => {
      if (a.isPinned !== b.isPinned) return a.isPinned ? -1 : 1;
      return (b.updatedAt ?? 0) - (a.updatedAt ?? 0);
    });
  }, [contacts, sessionsByBot, meetingRoomActive, activeBotID, cleanQuery]);

  const showHomeRow =
    !cleanQuery ||
    "总管主页".includes(cleanQuery) ||
    "butler home".includes(cleanQuery) ||
    "home".includes(cleanQuery);

  return (
    <div className="flex flex-col gap-3">
      {/* Pinned Butler Home Entry */}
      {showHomeRow && (
        <div className="flex flex-col">
          <button
            type="button"
            onClick={() => {
              onSetConfirmTargetID(null);
              onOpenHome();
            }}
            className={`flex min-h-[40px] w-full items-center gap-2 rounded-[9px] px-2 py-1.5 text-left transition-colors ${
              isHomeActive ? "bg-surface text-ink shadow-hairline" : "text-ink-2 hover:bg-hover hover:text-ink"
            }`}
          >
            <span className="flex size-7 shrink-0 items-center justify-center rounded-[8px] bg-inset text-ink-2 shadow-hairline">
              <svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.9" strokeLinecap="round" strokeLinejoin="round">
                <rect x="3" y="3" width="8" height="8" rx="2" />
                <rect x="13" y="3" width="8" height="5" rx="1.8" />
                <rect x="13" y="11" width="8" height="10" rx="2" />
                <rect x="3" y="14" width="8" height="7" rx="1.8" />
              </svg>
            </span>
            <span className="min-w-0 flex-1 truncate text-[13.5px] font-medium text-ink">
              {locale === "zh" ? "总管主页" : "Butler Home"}
            </span>
            {homeNeedsYouCount > 0 && (
              <span className="inline-flex h-[17px] min-w-[17px] shrink-0 items-center justify-center rounded-full bg-accent px-1.5 text-[10.5px] font-semibold tabular-nums text-white">
                {homeNeedsYouCount > 99 ? "99+" : homeNeedsYouCount}
              </span>
            )}
          </button>
        </div>
      )}

      {/* Direct Message History */}
      <div className="flex flex-col gap-0.5">
        <div className="mx-1.5 mb-1 flex items-center justify-between">
          <button
            type="button"
            onClick={() => onToggleGroupCollapsed("chats")}
            className="flex items-center gap-1 text-[11.5px] font-medium text-ink-3 hover:text-ink"
          >
            <svg
              width="10"
              height="10"
              viewBox="0 0 24 24"
              fill="none"
              stroke="currentColor"
              strokeWidth="2.2"
              strokeLinecap="round"
              className={`transition-transform duration-150 ${collapsedGroupMap.chats ? "" : "rotate-90"}`}
            >
              <path d="M9 6l6 6-6 6" />
            </svg>
            <span>{locale === "zh" ? "私聊" : "Direct"}</span>
          </button>
        </div>

        {!collapsedGroupMap.chats && (
          chattedBots.length === 0 ? (
            <div className="px-2.5 py-2 text-[12px] text-ink-3">
              {locale === "zh" ? "暂无聊天记录" : "No chats yet"}
            </div>
          ) : (
            <GlideMenu rowSelector="[data-row]" highlightClassName="sidebar-glide-highlight rounded-[8px] bg-hover-2" className="flex flex-col gap-0.5">
              {chattedBots.map((bot) => {
                const subSessions = sessionsByBot[bot.id] ?? [];
                const isBotActive = !isHomeActive && !meetingRoomActive && activeBotID === bot.id;
                const hasMultiple = subSessions.length > 1;
                const isExpanded = hasMultiple && Boolean(expandedBots[bot.id]);
                const confirmClearID = `clearbot:${bot.id}`;
                const isConfirmingClear = confirmTargetID === confirmClearID;
                const rel = formatRelativeTime(bot.updatedAt, locale);
                const snippet = bot.lastMessagePreview?.trim() || "";

                return (
                  <div key={bot.id} className="flex flex-col gap-0.5">
                    <div
                      data-row
                      className={`group/bot relative z-10 flex w-full items-center gap-1.5 rounded-[8px] px-1.5 py-1.5 transition-colors ${
                        isBotActive ? "bg-surface text-ink shadow-hairline" : "text-ink-2 hover:text-ink"
                      }`}
                    >
                      {hasMultiple ? (
                        <button
                          type="button"
                          onClick={() => onToggleBotExpanded(bot.id)}
                          aria-label="Toggle sessions"
                          className="flex size-4 shrink-0 items-center justify-center text-ink-3 hover:text-ink"
                        >
                          <svg
                            width="9"
                            height="9"
                            viewBox="0 0 24 24"
                            fill="none"
                            stroke="currentColor"
                            strokeWidth="2.3"
                            strokeLinecap="round"
                            className={`transition-transform duration-150 ${isExpanded ? "rotate-90" : ""}`}
                          >
                            <path d="M9 6l6 6-6 6" />
                          </svg>
                        </button>
                      ) : (
                        <span className="w-1 shrink-0" />
                      )}

                      <button
                        type="button"
                        onClick={() => {
                          onSetConfirmTargetID(null);
                          onOpenDirectChat(bot.id);
                        }}
                        className="flex min-w-0 flex-1 items-center gap-2 text-left"
                      >
                        <ContactAvatar name={bot.name} avatarURL={bot.avatarURL} accentHex={bot.accentHex} sizeClass="size-7" roundedClass="rounded-[8px]" />
                        <div className="min-w-0 flex-1">
                          <div className="flex items-center justify-between gap-1">
                            <span className="truncate text-[13.5px] font-medium text-ink">{bot.name}</span>
                            {rel && (
                              <span className="shrink-0 text-[11px] tabular-nums text-ink-3 group-hover/bot:hidden">
                                {rel}
                              </span>
                            )}
                          </div>
                          {snippet && (
                            <div className="truncate text-[12px] text-ink-3">{snippet}</div>
                          )}
                        </div>
                      </button>

                      {bot.unreadCount > 0 && (
                        <span className="inline-flex h-[16px] min-w-[16px] shrink-0 items-center justify-center rounded-full bg-green px-1 text-[10px] font-semibold tabular-nums text-white group-hover/bot:hidden">
                          {bot.unreadCount > 99 ? "99+" : bot.unreadCount}
                        </span>
                      )}

                      <div className={`${isConfirmingClear ? "flex" : "hidden group-hover/bot:flex"} shrink-0 items-center gap-0.5`}>
                        {!isConfirmingClear && (
                          <button
                            type="button"
                            onClick={(e) => {
                              e.stopPropagation();
                              onNewBotSession(bot.id);
                            }}
                            title={locale === "zh" ? "新建会话" : "New Session"}
                            className="flex size-5 items-center justify-center rounded-[5px] text-ink-3 hover:bg-hover-2 hover:text-ink"
                          >
                            <svg width="11" height="11" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.2" strokeLinecap="round">
                              <path d="M12 5v14M5 12h14" />
                            </svg>
                          </button>
                        )}
                        {onDeleteBotHistory && subSessions.length > 0 && (
                          isConfirmingClear ? (
                            <button
                              type="button"
                              onClick={(e) => {
                                e.stopPropagation();
                                onSetConfirmTargetID(null);
                                onDeleteBotHistory(bot.id);
                              }}
                              onMouseLeave={() => onSetConfirmTargetID(null)}
                              className="rounded-[5px] bg-red px-1.5 py-0.5 text-[10.5px] font-medium text-white"
                            >
                              {locale === "zh" ? "全删" : "Clear"}
                            </button>
                          ) : (
                            <button
                              type="button"
                              onClick={(e) => {
                                e.stopPropagation();
                                onSetConfirmTargetID(confirmClearID);
                              }}
                              title={locale === "zh" ? "删除全部会话" : "Delete all sessions"}
                              className="flex size-5 items-center justify-center rounded-[5px] text-ink-3 hover:bg-hover-2 hover:text-red"
                            >
                              <svg width="11" height="11" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round">
                                <path d="M3 6h18M8 6V4h8v2M19 6l-1 14H6L5 6" />
                              </svg>
                            </button>
                          )
                        )}
                      </div>
                    </div>

                    {isExpanded && (
                      <div className="ml-5 flex flex-col gap-0.5 border-l border-line pl-1.5">
                        {subSessions.map((sub) => {
                          const isSubActive = isBotActive && activeSessionID === sub.id;
                          const subRel = formatRelativeTime(sub.updatedAt, locale);
                          const previewLabel = sub.lastMessagePreview?.trim() || sub.title;
                          return (
                            <div
                              key={sub.id}
                              className={`group/sub flex items-center gap-1 rounded-[7px] px-2 py-1 transition-colors ${
                                isSubActive ? "bg-hover-2 text-ink" : "text-ink-3 hover:bg-hover hover:text-ink"
                              }`}
                            >
                              <button
                                type="button"
                                onClick={() => onSelectSession(sub.id)}
                                className="flex min-w-0 flex-1 items-center justify-between gap-1.5 text-left"
                              >
                                <span className="truncate text-[12px] font-medium">{previewLabel}</span>
                                {(sub.unreadCount ?? 0) > 0 ? (
                                  <span className="size-1.5 shrink-0 rounded-full bg-green" />
                                ) : (
                                  subRel && (
                                    <span className="shrink-0 text-[10.5px] tabular-nums text-ink-3 group-hover/sub:hidden">
                                      {subRel}
                                    </span>
                                  )
                                )}
                              </button>
                              <button
                                type="button"
                                onClick={(e) => {
                                  e.stopPropagation();
                                  onDeleteSession(sub.id);
                                }}
                                title={locale === "zh" ? "删除会话" : "Delete session"}
                                className="hidden size-4 shrink-0 items-center justify-center rounded-[4px] text-ink-3 group-hover/sub:flex hover:text-red"
                              >
                                <svg width="10" height="10" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.2" strokeLinecap="round">
                                  <path d="M18 6L6 18M6 6l12 12" />
                                </svg>
                              </button>
                            </div>
                          );
                        })}
                      </div>
                    )}
                  </div>
                );
              })}
            </GlideMenu>
          )
        )}
      </div>

      {/* Group Chats */}
      <div className="flex flex-col gap-0.5">
        <div className="mx-1.5 mb-1 flex items-center justify-between">
          <button
            type="button"
            onClick={() => onToggleGroupCollapsed("groups")}
            className="flex items-center gap-1 text-[11.5px] font-medium text-ink-3 hover:text-ink"
          >
            <svg
              width="10"
              height="10"
              viewBox="0 0 24 24"
              fill="none"
              stroke="currentColor"
              strokeWidth="2.2"
              strokeLinecap="round"
              className={`transition-transform duration-150 ${collapsedGroupMap.groups ? "" : "rotate-90"}`}
            >
              <path d="M9 6l6 6-6 6" />
            </svg>
            <span>{locale === "zh" ? "群聊" : "Groups"}</span>
          </button>
          <button
            type="button"
            onClick={onNewGroup}
            className="flex h-5 items-center gap-1 rounded-[5px] px-1.5 text-[11px] font-medium text-ink-2 transition-colors hover:bg-hover-2 hover:text-ink"
          >
            <svg width="10" height="10" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.2" strokeLinecap="round">
              <path d="M12 5v14M5 12h14" />
            </svg>
            <span>{locale === "zh" ? "拉群" : "New"}</span>
          </button>
        </div>

        {!collapsedGroupMap.groups && (
          <div className="flex flex-col gap-0.5">
            {groups.map((g) => {
              const isActive = !isHomeActive && meetingRoomActive && activeMeetingSessionID === g.id;
              const relTime = formatRelativeTime(g.updatedAt, locale);
              const confirmGrpID = `grp:${g.id}`;
              const isConfirming = confirmTargetID === confirmGrpID;
              return (
                <div
                  key={g.id}
                  className={`group/item relative flex w-full items-center gap-2 rounded-[8px] px-2 py-1.5 transition-colors ${
                    isActive ? "bg-surface text-ink shadow-hairline" : "text-ink-2 hover:bg-hover hover:text-ink"
                  }`}
                >
                  <button
                    type="button"
                    onClick={() => {
                      onSetConfirmTargetID(null);
                      onSelectMeetingSession(g.id);
                    }}
                    className="flex min-w-0 flex-1 items-center gap-2 text-left"
                  >
                    <GroupAvatarMosaic participantIDs={g.participantIDs} contacts={contacts} />
                    <div className="min-w-0 flex-1">
                      <div className="flex items-center justify-between gap-1.5">
                        <span className="flex min-w-0 items-center gap-1 truncate text-[13px] font-medium text-ink">
                          <span className="truncate">{g.title}</span>
                          {meetingRoomIsConvening && isActive && (
                            <span className="size-1.5 shrink-0 rounded-full bg-green" />
                          )}
                        </span>
                        {relTime && (
                          <span className="shrink-0 text-[11px] tabular-nums text-ink-3 group-hover/item:hidden">{relTime}</span>
                        )}
                      </div>
                      <div className="truncate text-[11.5px] text-ink-3 tabular-nums">
                        {g.lastMessagePreview?.trim()
                          ? g.lastMessagePreview
                          : locale === "zh"
                            ? `${g.participantIDs.length} 人`
                            : `${g.participantIDs.length}`}
                      </div>
                    </div>
                  </button>

                  {isConfirming ? (
                    <button
                      type="button"
                      onClick={(e) => {
                        e.stopPropagation();
                        onSetConfirmTargetID(null);
                        onDissolveMeetingSession?.(g.id);
                      }}
                      onMouseLeave={() => onSetConfirmTargetID(null)}
                      className="shrink-0 rounded-[5px] bg-red px-1.5 py-0.5 text-[10.5px] font-medium text-white"
                    >
                      {locale === "zh" ? "解散" : "Dissolve"}
                    </button>
                  ) : (
                    <div className="hidden shrink-0 items-center gap-0.5 group-hover/item:flex">
                      {onTogglePinMeetingSession && (
                        <button
                          type="button"
                          onClick={(e) => {
                            e.stopPropagation();
                            onTogglePinMeetingSession(g.id);
                          }}
                          title={g.isPinned ? (locale === "zh" ? "取消置顶" : "Unpin") : locale === "zh" ? "置顶" : "Pin"}
                          className={`flex size-5 items-center justify-center rounded-[5px] hover:bg-hover-2 ${
                            g.isPinned ? "text-ink" : "text-ink-3"
                          }`}
                        >
                          <svg width="10" height="10" viewBox="0 0 24 24" fill={g.isPinned ? "currentColor" : "none"} stroke="currentColor" strokeWidth="2.1">
                            <path d="M12 17v5M5 9l7-7 7 7-3 3v4H8v-4z" />
                          </svg>
                        </button>
                      )}
                      {onDissolveMeetingSession && (
                        <button
                          type="button"
                          onClick={(e) => {
                            e.stopPropagation();
                            onSetConfirmTargetID(confirmGrpID);
                          }}
                          title={locale === "zh" ? "解散群聊" : "Dissolve group"}
                          className="flex size-5 items-center justify-center rounded-[5px] text-ink-3 hover:bg-hover-2 hover:text-red"
                        >
                          <svg width="11" height="11" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round">
                            <path d="M18 6L6 18M6 6l12 12" />
                          </svg>
                        </button>
                      )}
                    </div>
                  )}
                </div>
              );
            })}
          </div>
        )}
      </div>
    </div>
  );
});

const ContactsTabList = memo(function ContactsTabList({
  contacts,
  activeBotID,
  meetingRoomActive,
  locale,
  cleanQuery,
  onOpenDirectChat,
  onNewGroup,
  onOpenCreateBotSheet,
}: {
  contacts: ContactSummary[];
  activeBotID: string;
  meetingRoomActive: boolean;
  locale: "zh" | "en";
  cleanQuery: string;
  onOpenDirectChat: (botID: string) => void;
  onNewGroup: () => void;
  onOpenCreateBotSheet?: () => void;
}) {
  const filtered = useMemo(() => {
    if (!cleanQuery) return contacts;
    return contacts.filter(
      (c) =>
        c.name.toLowerCase().includes(cleanQuery) ||
        c.nickname.toLowerCase().includes(cleanQuery) ||
        c.tagline.toLowerCase().includes(cleanQuery),
    );
  }, [contacts, cleanQuery]);

  const sections = useMemo(() => {
    const butlerList = filtered.filter((c) => c.isButler);
    const builtInList = filtered.filter((c) => !c.isButler && !c.isCustom);
    const customList = filtered.filter((c) => c.isCustom);
    return [
      { key: "butler", label: locale === "zh" ? "总管" : "Chief", items: butlerList },
      { key: "builtin", label: locale === "zh" ? "内置助手" : "Specialists", items: builtInList },
      { key: "custom", label: locale === "zh" ? "自定义" : "Custom", items: customList },
    ].filter((s) => s.items.length > 0);
  }, [filtered, locale]);

  return (
    <div className="flex flex-col gap-3">
      <div className="mx-1.5 flex items-center justify-between gap-1.5">
        <button
          type="button"
          onClick={onNewGroup}
          className="flex h-6.5 flex-1 items-center justify-center gap-1 rounded-[7px] bg-inset text-[11.5px] font-medium text-ink-2 transition-colors hover:bg-hover-2 hover:text-ink"
        >
          <span>+ {locale === "zh" ? "拉群" : "New Group"}</span>
        </button>
        {onOpenCreateBotSheet && (
          <button
            type="button"
            onClick={onOpenCreateBotSheet}
            className="flex h-6.5 flex-1 items-center justify-center gap-1 rounded-[7px] bg-inset text-[11.5px] font-medium text-ink-2 transition-colors hover:bg-hover-2 hover:text-ink"
          >
            <span>+ {locale === "zh" ? "新建 Bot" : "New Bot"}</span>
          </button>
        )}
      </div>

      {sections.map((section) => (
        <div key={section.key} className="flex flex-col gap-0.5">
          <div className="mx-2 mb-0.5 text-[11.5px] font-medium text-ink-3">{section.label}</div>
          {section.items.map((bot) => {
            const isSelected = !meetingRoomActive && activeBotID === bot.id;
            return (
              <button
                key={bot.id}
                type="button"
                onClick={() => onOpenDirectChat(bot.id)}
                className={`flex w-full items-center gap-2.5 rounded-[8px] px-2 py-1.5 text-left transition-colors ${
                  isSelected ? "bg-surface text-ink shadow-hairline" : "text-ink-2 hover:bg-hover hover:text-ink"
                }`}
              >
                <ContactAvatar name={bot.name} avatarURL={bot.avatarURL} accentHex={bot.accentHex} sizeClass="size-7.5" />
                <div className="min-w-0 flex-1">
                  <div className="truncate text-[13px] font-medium text-ink">{bot.name}</div>
                  {bot.tagline && (
                    <div className="truncate text-[11.5px] text-ink-3">{bot.tagline}</div>
                  )}
                </div>
              </button>
            );
          })}
        </div>
      ))}
    </div>
  );
});

const BoardSidebarNav = memo(function BoardSidebarNav({
  botActivities,
  boardFilter,
  locale,
  onSelectBoardFilter,
  onOpenDirectChat,
}: {
  botActivities: BotActivityItem[];
  boardFilter: BoardFilter;
  locale: "zh" | "en";
  onSelectBoardFilter: (filter: BoardFilter) => void;
  onOpenDirectChat: (botID: string) => void;
}) {
  const counts = useMemo(() => {
    let working = 0;
    let active = 0;
    let standby = 0;
    for (const item of botActivities) {
      if (item.status === "working") working += 1;
      else if (item.status === "active") active += 1;
      else standby += 1;
    }
    return { all: botActivities.length, working, active, standby };
  }, [botActivities]);

  const busyBots = useMemo(
    () => botActivities.filter((item) => item.status === "working" || item.status === "active"),
    [botActivities],
  );

  const filterRows: Array<{ key: BoardFilter; label: string; count: number; dotClass: string }> = [
    { key: "all", label: locale === "zh" ? "全部状态" : "All", count: counts.all, dotClass: "bg-ink-3" },
    { key: "working", label: locale === "zh" ? "进行中" : "Working", count: counts.working, dotClass: "bg-accent" },
    { key: "active", label: locale === "zh" ? "今日活跃" : "Active Today", count: counts.active, dotClass: "bg-green" },
    { key: "standby", label: locale === "zh" ? "待命" : "Standby", count: counts.standby, dotClass: "bg-line-strong" },
  ];

  return (
    <div className="flex flex-col gap-3">
      <div className="flex flex-col gap-0.5">
        <div className="mx-2 mb-0.5 text-[11.5px] font-medium text-ink-3">
          {locale === "zh" ? "状态筛选" : "Views"}
        </div>
        {filterRows.map((row) => {
          const isSelected = boardFilter === row.key;
          return (
            <button
              key={row.key}
              type="button"
              onClick={() => onSelectBoardFilter(row.key)}
              className={`flex w-full items-center justify-between rounded-[8px] px-2.5 py-1.5 text-[12.5px] transition-colors ${
                isSelected ? "bg-surface font-medium text-ink shadow-hairline" : "text-ink-2 hover:bg-hover hover:text-ink"
              }`}
            >
              <span className="flex items-center gap-2">
                <span className={`size-1.5 rounded-full ${row.dotClass}`} />
                <span>{row.label}</span>
              </span>
              <span className="text-[11.5px] tabular-nums text-ink-3">{row.count}</span>
            </button>
          );
        })}
      </div>

      {busyBots.length > 0 && (
        <div className="flex flex-col gap-0.5">
          <div className="mx-2 mb-0.5 text-[11.5px] font-medium text-ink-3">
            {locale === "zh" ? "活跃成员" : "Active"}
          </div>
          {busyBots.map((act) => (
            <button
              key={act.id}
              type="button"
              onClick={() => onOpenDirectChat(act.botID)}
              className="flex w-full items-center gap-2 rounded-[8px] px-2 py-1.5 text-left transition-colors hover:bg-hover"
            >
              <ContactAvatar name={act.botName} avatarURL={act.botAvatarURL} accentHex={act.botAccentHex} sizeClass="size-6.5" />
              <div className="min-w-0 flex-1">
                <div className="truncate text-[12.5px] font-medium text-ink">{act.botName}</div>
                {act.currentTaskTitle && (
                  <div className="truncate text-[11.5px] text-ink-3">{act.currentTaskTitle}</div>
                )}
              </div>
            </button>
          ))}
        </div>
      )}
    </div>
  );
});

export type IMSidebarProps = {
  contacts: ContactSummary[];
  sessions: SessionSummary[];
  activeBotID: string;
  activeSessionID: string;
  totalUnread: number;
  collapsed: boolean;
  locale: "zh" | "en";
  sidebarTab: SidebarTab;
  boardFilter: BoardFilter;
  botActivities?: BotActivityItem[];
  meetingRoomActive?: boolean;
  meetingRoomIsConvening?: boolean;
  meetingRoomSessions?: MeetingRoomSessionSummary[];
  activeMeetingSessionID?: string;
  homeNeedsYouCount?: number;
  onToggleCollapse: () => void;
  onSelectSidebarTab: (tab: SidebarTab) => void;
  onSelectBoardFilter: (filter: BoardFilter) => void;
  onOpenDirectChat: (botID: string) => void;
  onSelectSession: (sessionID: string) => void;
  onDeleteSession: (sessionID: string) => void;
  onNewBotSession: (botID: string) => void;
  onDeleteBotHistory?: (botID: string) => void;
  onNewGroup: () => void;
  onSelectMeetingSession: (id: string) => void;
  onTogglePinMeetingSession?: (id: string) => void;
  onDissolveMeetingSession?: (id: string) => void;
  onOpenCreateBotSheet?: () => void;
  onOpenSettings: () => void;
};

const IMSidebar = memo(function IMSidebar({
  contacts,
  sessions,
  activeBotID,
  activeSessionID,
  totalUnread,
  collapsed,
  locale,
  sidebarTab,
  boardFilter,
  botActivities = [],
  meetingRoomActive = false,
  meetingRoomIsConvening = false,
  meetingRoomSessions = [],
  activeMeetingSessionID = "",
  homeNeedsYouCount = 0,
  onToggleCollapse,
  onSelectSidebarTab,
  onSelectBoardFilter,
  onOpenDirectChat,
  onSelectSession,
  onDeleteSession,
  onNewBotSession,
  onDeleteBotHistory,
  onNewGroup,
  onSelectMeetingSession,
  onTogglePinMeetingSession,
  onDissolveMeetingSession,
  onOpenCreateBotSheet,
  onOpenSettings,
}: IMSidebarProps) {
  const [searchOpen, setSearchOpen] = useState(false);
  const [query, setQuery] = useState("");
  const [collapsedGroupMap, setCollapsedGroupMap] = useState<Record<string, boolean>>(() => loadCollapsedGroups());
  const [expandedBots, setExpandedBots] = useState<Record<string, boolean>>(() => ({ [activeBotID]: true }));
  const [confirmTargetID, setConfirmTargetID] = useState<string | null>(null);
  const searchRef = useRef<HTMLInputElement>(null);

  useEffect(() => {
    if (searchOpen) searchRef.current?.focus();
  }, [searchOpen]);

  useEffect(() => {
    if (collapsed && searchOpen) {
      setSearchOpen(false);
      setQuery("");
    }
  }, [collapsed, searchOpen]);

  useEffect(() => {
    if (activeBotID) {
      setExpandedBots((prev) => (prev[activeBotID] ? prev : { ...prev, [activeBotID]: true }));
    }
  }, [activeBotID]);

  const toggleGroupCollapsed = useCallback((groupKey: string) => {
    setCollapsedGroupMap((prev) => {
      const next = { ...prev, [groupKey]: !prev[groupKey] };
      saveCollapsedGroups(next);
      return next;
    });
  }, []);

  const toggleBotExpanded = useCallback((botID: string) => {
    setExpandedBots((prev) => ({ ...prev, [botID]: !prev[botID] }));
  }, []);

  const cleanQuery = query.trim().toLowerCase();

  const sessionsByBot = useMemo(() => {
    const map: Record<string, SessionSummary[]> = {};
    for (const s of sessions) {
      const bid = s.botID || "butler";
      if (!map[bid]) map[bid] = [];
      map[bid].push(s);
    }
    for (const bid of Object.keys(map)) {
      map[bid].sort((a, b) => {
        if (a.isPinned !== b.isPinned) return a.isPinned ? -1 : 1;
        return (b.updatedAt ?? 0) - (a.updatedAt ?? 0);
      });
      const isSessionEmpty = (s: SessionSummary) =>
        (s.messageCount ?? 0) === 0 && !s.lastMessagePreview?.trim();
      const hasActiveEmpty = map[bid].some((s) => s.id === activeSessionID && isSessionEmpty(s));
      let keptEmpty = false;
      map[bid] = map[bid].filter((s) => {
        if (!isSessionEmpty(s)) return true;
        if (hasActiveEmpty) return s.id === activeSessionID;
        if (!keptEmpty) {
          keptEmpty = true;
          return true;
        }
        return false;
      });
    }
    return map;
  }, [sessions, activeSessionID]);

  const filteredGroups = useMemo(() => {
    const sorted = [...meetingRoomSessions].sort((a, b) => {
      if (a.isPinned !== b.isPinned) return a.isPinned ? -1 : 1;
      return (b.updatedAt ?? 0) - (a.updatedAt ?? 0);
    });
    if (!cleanQuery) return sorted;
    return sorted.filter((g) => g.title.toLowerCase().includes(cleanQuery));
  }, [meetingRoomSessions, cleanQuery]);

  const railContacts = useMemo(() => {
    const ranked = [...contacts].sort((a, b) => {
      if ((a.unreadCount > 0) !== (b.unreadCount > 0)) return a.unreadCount > 0 ? -1 : 1;
      if (a.isButler !== b.isButler) return a.isButler ? -1 : 1;
      return (b.updatedAt ?? 0) - (a.updatedAt ?? 0);
    });
    return ranked.slice(0, 8);
  }, [contacts]);

  return (
    <aside
      data-sidebar-collapsed={collapsed}
      aria-label="Sessions navigation"
      className="relative flex h-full shrink-0 overflow-hidden border-r border-line bg-canvas transition-[width]"
      style={{
        width: collapsed ? 50 : 254,
        transitionDuration: "220ms",
        transitionTimingFunction: "cubic-bezier(0.32, 0.72, 0, 1)",
        willChange: "width",
      }}
    >
      {collapsed && (
        <div className="absolute inset-0 z-10 flex flex-col items-center py-2">
          <button
            type="button"
            onClick={onToggleCollapse}
            title={locale === "zh" ? "展开侧栏" : "Expand sidebar"}
            className="flex size-8 items-center justify-center rounded-[7px] text-ink-3 transition-colors hover:bg-hover-2 hover:text-ink"
          >
            <svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.9" strokeLinecap="round">
              <rect x="3" y="4" width="18" height="16" rx="2.5" />
              <path d="M9 4v16" />
            </svg>
          </button>

          <div className="mt-3 flex flex-1 flex-col items-center gap-2 overflow-y-auto px-1">
            <button
              type="button"
              onClick={() => onSelectSidebarTab("home")}
              title={locale === "zh" ? "总管主页" : "Butler Home"}
              className={`relative flex size-8 items-center justify-center rounded-[8px] transition-colors ${
                sidebarTab === "home" ? "bg-surface text-ink shadow-hairline" : "text-ink-3 hover:bg-hover hover:text-ink"
              }`}
            >
              <svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.9" strokeLinecap="round" strokeLinejoin="round">
                <rect x="3" y="3" width="8" height="8" rx="2" />
                <rect x="13" y="3" width="8" height="5" rx="1.8" />
                <rect x="13" y="11" width="8" height="10" rx="2" />
                <rect x="3" y="14" width="8" height="7" rx="1.8" />
              </svg>
              {homeNeedsYouCount > 0 && (
                <span className="absolute right-0.5 top-0.5 size-1.5 rounded-full bg-accent" />
              )}
            </button>

            {railContacts.map((c) => {
              const isSelected = sidebarTab === "messages" && !meetingRoomActive && activeBotID === c.id;
              return (
                <button
                  key={c.id}
                  type="button"
                  onClick={() => onOpenDirectChat(c.id)}
                  title={c.name}
                  className={`relative rounded-[8px] p-0.5 transition-colors ${
                    isSelected ? "bg-surface shadow-hairline" : "hover:bg-hover"
                  }`}
                >
                  <ContactAvatar name={c.name} avatarURL={c.avatarURL} accentHex={c.accentHex} sizeClass="size-7" roundedClass="rounded-[8px]" />
                  {c.unreadCount > 0 && (
                    <span className="absolute -right-0.5 -top-0.5 size-2 rounded-full bg-green ring-[1.5px] ring-canvas" />
                  )}
                </button>
              );
            })}
          </div>
        </div>
      )}

      <div className={`flex min-h-0 w-[254px] shrink-0 flex-col py-2 transition-opacity duration-150 ${collapsed ? "pointer-events-none opacity-0" : "opacity-100"}`}>
        {/* Header: collapse + 消息 | 联系人 | 看板 + search */}
        <div className="mx-2 flex items-center gap-1">
          <button
            type="button"
            onClick={onToggleCollapse}
            title={locale === "zh" ? "收起侧栏" : "Collapse sidebar"}
            className="flex size-7 shrink-0 items-center justify-center rounded-[7px] text-ink-3 transition-colors hover:bg-hover-2 hover:text-ink"
          >
            <svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.9" strokeLinecap="round">
              <rect x="3" y="4" width="18" height="16" rx="2.5" />
              <path d="M9 4v16" />
            </svg>
          </button>

          <div className="flex min-w-0 flex-1 items-center rounded-[9px] bg-inset p-[3px] shadow-hairline">
            <button
              type="button"
              onClick={() => onSelectSidebarTab("messages")}
              className={`flex h-[24px] flex-1 items-center justify-center gap-1 whitespace-nowrap rounded-[6px] px-1.5 text-[11.5px] font-medium transition-colors ${
                sidebarTab === "messages" || sidebarTab === "home"
                  ? "bg-surface text-ink shadow-hairline"
                  : "text-ink-3 hover:text-ink"
              }`}
            >
              <svg width="11.5" height="11.5" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" className="shrink-0">
                <path d="M21 12a8.5 8.5 0 0 1-12.3 7.6L4 21l1.4-4.5A8.5 8.5 0 1 1 21 12z" />
              </svg>
              <span>{locale === "zh" ? "消息" : "Chats"}</span>
              {totalUnread > 0 && (
                <span className="inline-flex min-w-[15px] items-center justify-center rounded-full bg-ink/85 px-1 text-[10px] font-semibold tabular-nums text-page">
                  {totalUnread > 99 ? "99+" : totalUnread}
                </span>
              )}
            </button>
            <button
              type="button"
              onClick={() => onSelectSidebarTab("contacts")}
              className={`flex h-[24px] flex-1 items-center justify-center gap-1 whitespace-nowrap rounded-[6px] px-1.5 text-[11.5px] font-medium transition-colors ${
                sidebarTab === "contacts" ? "bg-surface text-ink shadow-hairline" : "text-ink-3 hover:text-ink"
              }`}
            >
              <svg width="11.5" height="11.5" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" className="shrink-0">
                <circle cx="9" cy="8.5" r="3" />
                <path d="M3.5 19a5.5 5.5 0 0 1 11 0" />
                <circle cx="17.5" cy="9.5" r="2.2" />
                <path d="M16.5 19a4.2 4.2 0 0 1 4-4" />
              </svg>
              <span>{locale === "zh" ? "联系人" : "People"}</span>
            </button>
            <button
              type="button"
              onClick={() => onSelectSidebarTab("board")}
              className={`flex h-[24px] flex-1 items-center justify-center gap-1 whitespace-nowrap rounded-[6px] px-1.5 text-[11.5px] font-medium transition-colors ${
                sidebarTab === "board" ? "bg-surface text-ink shadow-hairline" : "text-ink-3 hover:text-ink"
              }`}
            >
              <svg width="11.5" height="11.5" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" className="shrink-0">
                <rect x="3" y="4" width="18" height="16" rx="2.5" />
                <path d="M8 15v-3M12 15V9M16 15v-5" />
              </svg>
              <span>{locale === "zh" ? "看板" : "Board"}</span>
            </button>
          </div>

          <button
            type="button"
            aria-label="Search"
            onClick={() => setSearchOpen((v) => !v)}
            className={`flex size-7 shrink-0 items-center justify-center rounded-[7px] transition-colors ${
              searchOpen ? "bg-hover-2 text-ink" : "text-ink-3 hover:bg-hover-2 hover:text-ink"
            }`}
          >
            <svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round">
              <circle cx="11" cy="11" r="7" />
              <path d="M21 21l-4.3-4.3" />
            </svg>
          </button>
        </div>

        {searchOpen && (
          <div className="mx-2.5 mt-2 flex h-7.5 items-center rounded-[8px] bg-surface px-2 shadow-hairline">
            <svg width="12" height="12" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" className="shrink-0 text-ink-3">
              <circle cx="11" cy="11" r="7" />
              <path d="M21 21l-4.3-4.3" />
            </svg>
            <input
              ref={searchRef}
              value={query}
              onChange={(e) => setQuery(e.target.value)}
              onKeyDown={(e) => {
                if (e.key === "Escape") {
                  setSearchOpen(false);
                  setQuery("");
                }
              }}
              placeholder={locale === "zh" ? "搜索" : "Search"}
              className="ml-1.5 min-w-0 flex-1 bg-transparent text-[12.5px] text-ink outline-none placeholder:text-ink-3 select-text"
            />
            {query && (
              <button
                type="button"
                aria-label="Clear search"
                onClick={() => setQuery("")}
                className="flex size-5 items-center justify-center text-ink-3 hover:text-ink"
              >
                <svg width="11" height="11" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.2" strokeLinecap="round">
                  <path d="M18 6L6 18M6 6l12 12" />
                </svg>
              </button>
            )}
          </div>
        )}

        <div className="bui-scroll mt-2.5 min-h-0 flex-1 overflow-y-auto px-1.5">
          {sidebarTab === "board" ? (
            <BoardSidebarNav
              botActivities={botActivities}
              boardFilter={boardFilter}
              locale={locale}
              onSelectBoardFilter={onSelectBoardFilter}
              onOpenDirectChat={onOpenDirectChat}
            />
          ) : sidebarTab === "contacts" ? (
            <ContactsTabList
              contacts={contacts}
              activeBotID={activeBotID}
              meetingRoomActive={meetingRoomActive}
              locale={locale}
              cleanQuery={cleanQuery}
              onOpenDirectChat={onOpenDirectChat}
              onNewGroup={onNewGroup}
              onOpenCreateBotSheet={onOpenCreateBotSheet}
            />
          ) : (
            <MessagesTabList
              contacts={contacts}
              sessionsByBot={sessionsByBot}
              groups={filteredGroups}
              activeBotID={activeBotID}
              activeSessionID={activeSessionID}
              meetingRoomActive={meetingRoomActive}
              meetingRoomIsConvening={meetingRoomIsConvening}
              activeMeetingSessionID={activeMeetingSessionID}
              isHomeActive={sidebarTab === "home"}
              homeNeedsYouCount={homeNeedsYouCount}
              locale={locale}
              cleanQuery={cleanQuery}
              collapsedGroupMap={collapsedGroupMap}
              expandedBots={expandedBots}
              confirmTargetID={confirmTargetID}
              onToggleGroupCollapsed={toggleGroupCollapsed}
              onToggleBotExpanded={toggleBotExpanded}
              onSetConfirmTargetID={setConfirmTargetID}
              onOpenHome={() => onSelectSidebarTab("home")}
              onOpenDirectChat={onOpenDirectChat}
              onSelectSession={onSelectSession}
              onNewBotSession={onNewBotSession}
              onDeleteSession={onDeleteSession}
              onDeleteBotHistory={onDeleteBotHistory}
              onNewGroup={onNewGroup}
              onSelectMeetingSession={onSelectMeetingSession}
              onTogglePinMeetingSession={onTogglePinMeetingSession}
              onDissolveMeetingSession={onDissolveMeetingSession}
            />
          )}
        </div>

        <div className="mx-2.5 mt-2 border-t border-line pt-2">
          <button
            type="button"
            onClick={onOpenSettings}
            className="flex h-8 w-full items-center justify-center gap-1.5 rounded-control bg-hover-2 text-[12.5px] font-medium text-ink transition-colors duration-150 hover:bg-line-strong"
          >
            <svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.9" strokeLinecap="round" strokeLinejoin="round">
              <circle cx="12" cy="12" r="3" />
              <path d="M19.4 15a1.65 1.65 0 0 0 .33 1.82l.06.06a2 2 0 1 1-2.83 2.83l-.06-.06a1.65 1.65 0 0 0-1.82-.33 1.65 1.65 0 0 0-1 1.51V21a2 2 0 0 1-4 0v-.09A1.65 1.65 0 0 0 9 19.4a1.65 1.65 0 0 0-1.82.33l-.06.06a2 2 0 1 1-2.83-2.83l.06-.06a1.65 1.65 0 0 0 .33-1.82 1.65 1.65 0 0 0-1.51-1H3a2 2 0 0 1 0-4h.09A1.65 1.65 0 0 0 4.6 9a1.65 1.65 0 0 0-.33-1.82l-.06-.06a2 2 0 1 1 2.83-2.83l.06.06a1.65 1.65 0 0 0 1.82.33H9a1.65 1.65 0 0 0 1-1.51V3a2 2 0 0 1 4 0v.09a1.65 1.65 0 0 0 1 1.51 1.65 1.65 0 0 0 1.82-.33l.06-.06a2 2 0 1 1 2.83 2.83l-.06.06a1.65 1.65 0 0 0-.33 1.82V9c.26.604.852.997 1.51 1H21a2 2 0 0 1 0 4h-.09a1.65 1.65 0 0 0-1.51 1z" />
            </svg>
            <span>{locale === "zh" ? "Bots 设置" : "Bots Settings"}</span>
          </button>
        </div>
      </div>
    </aside>
  );
});

export default IMSidebar;
