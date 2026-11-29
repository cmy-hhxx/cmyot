import { memo, useCallback, useEffect, useMemo, useRef, useState } from "react";
import GlideMenu from "./GlideMenu";
import type {
  BotActivityItem,
  ContactSummary,
  MeetingRoomSessionSummary,
  SessionSummary,
} from "../types";

const COLLAPSED_GROUPS_STORAGE_KEY = "cot.sidebar.collapsedGroups.v1";

type SidebarTab = "messages" | "board";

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

function ContactAvatar({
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
            <span className="text-[9px] font-bold leading-none">{m.name.slice(0, 1)}</span>
          )}
        </span>
      ))}
    </span>
  );
}

export type IMSidebarProps = {
  contacts: ContactSummary[];
  sessions: SessionSummary[];
  activeBotID: string;
  activeSessionID: string;
  totalUnread: number;
  collapsed: boolean;
  locale: "zh" | "en";
  mainView: "chat" | "board";
  botActivities?: BotActivityItem[];
  meetingRoomActive?: boolean;
  meetingRoomIsConvening?: boolean;
  meetingRoomSessions?: MeetingRoomSessionSummary[];
  activeMeetingSessionID?: string;
  onToggleCollapse: () => void;
  onSelectMainView: (view: "chat" | "board") => void;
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
  mainView,
  botActivities = [],
  meetingRoomActive = false,
  meetingRoomIsConvening = false,
  meetingRoomSessions = [],
  activeMeetingSessionID = "",
  onToggleCollapse,
  onSelectMainView,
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

  const activeTab: SidebarTab = mainView === "board" ? "board" : "messages";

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
    }
    return map;
  }, [sessions]);

  const filteredContacts = useMemo(() => {
    if (!cleanQuery) return contacts;
    return contacts.filter((c) => {
      const subMatches = (sessionsByBot[c.id] ?? []).some((s) =>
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
  }, [contacts, sessionsByBot, cleanQuery]);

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
        width: collapsed ? 50 : 238,
        transitionDuration: "220ms",
        transitionTimingFunction: "cubic-bezier(0.32, 0.72, 0, 1)",
        willChange: "width",
      }}
    >
      {/* Collapsed rail quick contacts */}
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
            {railContacts.map((c) => {
              const isSelected = mainView === "chat" && !meetingRoomActive && activeBotID === c.id;
              return (
                <button
                  key={c.id}
                  type="button"
                  onClick={() => {
                    onSelectMainView("chat");
                    onOpenDirectChat(c.id);
                  }}
                  title={c.name}
                  className={`relative rounded-[8px] p-0.5 transition-colors ${
                    isSelected ? "bg-surface shadow-hairline" : "hover:bg-hover"
                  }`}
                >
                  <ContactAvatar name={c.name} avatarURL={c.avatarURL} accentHex={c.accentHex} sizeClass="size-7" />
                  {c.unreadCount > 0 && (
                    <span className="absolute -right-0.5 -top-0.5 size-2 rounded-full bg-green ring-[1.5px] ring-canvas" />
                  )}
                </button>
              );
            })}
          </div>
        </div>
      )}

      {/* Full expanded sidebar */}
      <div className={`flex min-h-0 w-[238px] shrink-0 flex-col py-2 transition-opacity duration-150 ${collapsed ? "pointer-events-none opacity-0" : "opacity-100"}`}>
        {/* Header: collapse + 消息 / 看板 + search */}
        <div className="mx-2.5 flex items-center gap-1.5">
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

          <div className="flex min-w-0 flex-1 items-center rounded-[8px] bg-inset p-0.5 shadow-hairline">
            <button
              type="button"
              onClick={() => onSelectMainView("chat")}
              className={`flex h-6 flex-1 items-center justify-center gap-1 rounded-[6px] px-1.5 text-[12px] font-medium transition-colors ${
                activeTab === "messages" ? "bg-surface text-ink shadow-hairline" : "text-ink-3 hover:text-ink"
              }`}
            >
              <span>{locale === "zh" ? "消息" : "Chats"}</span>
              {totalUnread > 0 && (
                <span className="inline-flex min-w-[15px] items-center justify-center rounded-full bg-ink/85 px-1 text-[10px] font-semibold tabular-nums text-page">
                  {totalUnread > 99 ? "99+" : totalUnread}
                </span>
              )}
            </button>
            <button
              type="button"
              onClick={() => onSelectMainView("board")}
              className={`flex h-6 flex-1 items-center justify-center gap-1 rounded-[6px] px-1.5 text-[12px] font-medium transition-colors ${
                activeTab === "board" ? "bg-surface text-ink shadow-hairline" : "text-ink-3 hover:text-ink"
              }`}
            >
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

        {/* Inline search input */}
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

        {/* Scrollable body */}
        <div className="bui-scroll mt-2.5 min-h-0 flex-1 overflow-y-auto px-1.5">
          {activeTab === "board" ? (
            <div className="flex flex-col gap-1 px-0.5">
              {botActivities.map((act) => (
                <button
                  key={act.id}
                  type="button"
                  onClick={() => {
                    onSelectMainView("chat");
                    onOpenDirectChat(act.botID);
                  }}
                  className="flex w-full items-center gap-2 rounded-[8px] px-2 py-1.5 text-left transition-colors hover:bg-hover-2"
                >
                  <ContactAvatar name={act.botName} avatarURL={act.botAvatarURL} accentHex={act.botAccentHex} sizeClass="size-7" />
                  <div className="min-w-0 flex-1">
                    <div className="flex items-center justify-between gap-1.5">
                      <span className="truncate text-[13px] font-medium text-ink">{act.botName}</span>
                      <span className="shrink-0 text-[10.5px] text-ink-3">{act.moodLabel}</span>
                    </div>
                    <div className="truncate text-[11.5px] text-ink-3">{act.recentAction}</div>
                  </div>
                </button>
              ))}
            </div>
          ) : (
            <div className="flex flex-col gap-3">
              {/* Bots & Nested Sub-Sessions */}
              <div className="flex flex-col gap-0.5">
                <div className="mx-1.5 mb-1 flex items-center justify-between">
                  <button
                    type="button"
                    onClick={() => toggleGroupCollapsed("bots")}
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
                      className={`transition-transform duration-150 ${collapsedGroupMap.bots ? "" : "rotate-90"}`}
                    >
                      <path d="M9 6l6 6-6 6" />
                    </svg>
                    <span>{locale === "zh" ? "联系人" : "Bots"}</span>
                  </button>
                  {onOpenCreateBotSheet && (
                    <button
                      type="button"
                      onClick={onOpenCreateBotSheet}
                      title={locale === "zh" ? "新建 Bot" : "New Bot"}
                      className="flex size-5 items-center justify-center rounded-[5px] text-ink-3 hover:bg-hover-2 hover:text-ink"
                    >
                      <svg width="11" height="11" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.2" strokeLinecap="round">
                        <path d="M12 5v14M5 12h14" />
                      </svg>
                    </button>
                  )}
                </div>

                {!collapsedGroupMap.bots && (
                  <GlideMenu rowSelector="[data-row]" highlightClassName="sidebar-glide-highlight rounded-[8px] bg-hover-2" className="flex flex-col gap-0.5">
                    {filteredContacts.map((bot) => {
                      const subSessions = sessionsByBot[bot.id] ?? [];
                      const isBotActive = mainView === "chat" && !meetingRoomActive && activeBotID === bot.id;
                      const isExpanded = Boolean(expandedBots[bot.id]);
                      const confirmClearID = `clearbot:${bot.id}`;
                      const isConfirmingClear = confirmTargetID === confirmClearID;

                      return (
                        <div key={bot.id} className="flex flex-col gap-0.5">
                          <div
                            data-row
                            className={`group/bot relative z-10 flex w-full items-center gap-1.5 rounded-[8px] px-1.5 py-1.5 transition-colors ${
                              isBotActive ? "bg-surface text-ink shadow-hairline" : "text-ink-2 hover:text-ink"
                            }`}
                          >
                            <button
                              type="button"
                              onClick={() => toggleBotExpanded(bot.id)}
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

                            <button
                              type="button"
                              onClick={() => {
                                setConfirmTargetID(null);
                                onSelectMainView("chat");
                                onOpenDirectChat(bot.id);
                              }}
                              className="flex min-w-0 flex-1 items-center gap-2 text-left"
                            >
                              <ContactAvatar name={bot.name} avatarURL={bot.avatarURL} accentHex={bot.accentHex} sizeClass="size-6.5" />
                              <div className="min-w-0 flex-1">
                                <div className="flex items-center gap-1">
                                  <span className="truncate text-[13px] font-medium text-ink">{bot.name}</span>
                                  {bot.isButler && (
                                    <span className="shrink-0 rounded-[4px] bg-inset px-1 text-[10px] font-medium text-ink-3">
                                      {locale === "zh" ? "总管" : "Chief"}
                                    </span>
                                  )}
                                </div>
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
                                    onSelectMainView("chat");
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
                                      setConfirmTargetID(null);
                                      onDeleteBotHistory(bot.id);
                                    }}
                                    onMouseLeave={() => setConfirmTargetID(null)}
                                    className="rounded-[5px] bg-red px-1.5 py-0.5 text-[10px] font-medium text-white"
                                  >
                                    {locale === "zh" ? "全删" : "Clear All"}
                                  </button>
                                ) : (
                                  <button
                                    type="button"
                                    onClick={(e) => {
                                      e.stopPropagation();
                                      setConfirmTargetID(confirmClearID);
                                    }}
                                    title={locale === "zh" ? "删除该联系人全部会话" : "Delete all sessions"}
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

                          {/* Expandable sub-sessions list */}
                          {isExpanded && subSessions.length > 0 && (
                            <div className="ml-5 flex flex-col gap-0.5 border-l border-line pl-1.5">
                              {subSessions.map((sub) => {
                                const isSubActive = isBotActive && activeSessionID === sub.id;
                                const rel = formatRelativeTime(sub.updatedAt, locale);
                                const previewLabel = sub.lastMessagePreview?.trim() || sub.title;
                                return (
                                  <div
                                    key={sub.id}
                                    className={`group/sub flex items-center gap-1 rounded-[7px] px-2 py-1 transition-colors ${
                                      isSubActive
                                        ? "bg-hover-2 text-ink"
                                        : "text-ink-3 hover:bg-hover hover:text-ink"
                                    }`}
                                  >
                                    <button
                                      type="button"
                                      onClick={() => {
                                        onSelectMainView("chat");
                                        onSelectSession(sub.id);
                                      }}
                                      className="flex min-w-0 flex-1 items-center justify-between gap-1.5 text-left"
                                    >
                                      <span className="truncate text-[12px] font-medium">{previewLabel}</span>
                                      {(sub.unreadCount ?? 0) > 0 ? (
                                        <span className="size-1.5 shrink-0 rounded-full bg-green" />
                                      ) : (
                                        rel && (
                                          <span className="shrink-0 text-[10.5px] tabular-nums text-ink-3 group-hover/sub:hidden">
                                            {rel}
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
                )}
              </div>

              {/* Group Chats */}
              <div className="flex flex-col gap-0.5">
                <div className="mx-1.5 mb-1 flex items-center justify-between">
                  <button
                    type="button"
                    onClick={() => toggleGroupCollapsed("groups")}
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
                    {filteredGroups.map((g) => {
                      const isActive = mainView === "chat" && meetingRoomActive && activeMeetingSessionID === g.id;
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
                              setConfirmTargetID(null);
                              onSelectMainView("chat");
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
                                {locale === "zh" ? `${g.participantIDs.length} 人` : `${g.participantIDs.length}`}
                              </div>
                            </div>
                          </button>

                          {isConfirming ? (
                            <button
                              type="button"
                              onClick={(e) => {
                                e.stopPropagation();
                                setConfirmTargetID(null);
                                onDissolveMeetingSession?.(g.id);
                              }}
                              onMouseLeave={() => setConfirmTargetID(null)}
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
                                    setConfirmTargetID(confirmGrpID);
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
          )}
        </div>

        {/* Footer: Bots Settings */}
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
