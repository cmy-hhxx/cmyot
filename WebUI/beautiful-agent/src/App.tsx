import { memo, useCallback, useEffect, useMemo, useRef, useState, type CSSProperties } from "react";
import { copyTextWithFallback, postToNative } from "./bridge";
import BotActivityBoard from "./primitives/BotActivityBoard";
import ButlerHomeView from "./primitives/ButlerHomeView";
import BriefingCard from "./primitives/BriefingCard";
import CreateGroupModal from "./primitives/CreateGroupModal";
import LoadingState from "./primitives/LoadingState";
import MarkdownProse from "./primitives/MarkdownProse";
import NeedsYouCard from "./primitives/NeedsYouCard";
import MeetingRoomView from "./primitives/MeetingRoomView";
import { renderTextWithMentions } from "./primitives/MentionText";
import PromptBar, { type PromptBarHandle } from "./primitives/PromptBar";
import IMSidebar from "./primitives/IMSidebar";
import ThinkingState from "./primitives/ThinkingState";
import ToolChips from "./primitives/ToolChips";
import WorkReportCard from "./primitives/WorkReportCard";
import type {
  AgentMessage,
  AttachedDocumentRef,
  AutonomousDeliverable,
  BoardFilter,
  BoardTimelineEvent,
  BotActivityItem,
  BotMentionItem,
  ContactSummary,
  DocumentMentionItem,
  EffortLevel,
  HomeAutomationItem,
  HomeHistoryItem,
  HostState,
  MeetingRoomMessage,
  MeetingRoomParticipant,
  MeetingRoomSessionSummary,
  NeedsYouPayload,
  SidebarTab,
  StickerItem,
  StreamPatch,
} from "./types";

/* ─────────────────────────────────────────────────────────
 * COT BEAUTIFUL AGENT HARNESS
 *   · Workspace-scoped sessions with folder binding
 *   · Clean, distraction-free New Session empty state (no tiny text, no kernel jargon, no hook prompts)
 *   · @Document + @Bot multi-agent delegation
 *   · Borderless assistant prose directly on --page (14px base, ≥12.5px floor everywhere)
 * ───────────────────────────────────────────────────────── */

const SIDEBAR_TABS: readonly SidebarTab[] = ["messages", "contacts", "board", "home"];

const DEFAULT_STATE: HostState = {
  mode: "butler",
  isDark: false,
  locale: "zh",
  botName: "总管",
  botNickname: "总管",
  piAvailable: true,
  sessions: [],
  activeSessionID: "",
  messages: [],
  isStreaming: false,
  placeholder: "输入问题，输入 @ 引用文档或指派 Bots",
  availableModels: [],
  selectedModelID: "",
  selectedModelTitle: "",
  suggestions: [],
  contextSources: [],
  slashCommands: [],
  availableWorkspaces: [],
  availableDocuments: [],
  availableBots: [],
};

function homeRevealStyle(visible: boolean): CSSProperties {
  // Opacity + transform only: animating a blur filter repaints a large layer every frame.
  return {
    opacity: visible ? 1 : 0,
    transform: visible ? "translate3d(0, 0, 0)" : "translate3d(0, 12px, 0)",
    transition:
      "opacity 460ms cubic-bezier(0.16, 1, 0.3, 1), transform 460ms cubic-bezier(0.16, 1, 0.3, 1)",
  };
}

// Stable empty fallbacks so memoized children do not see a new array identity on every render.
const EMPTY_DOCUMENTS: DocumentMentionItem[] = [];
const EMPTY_BOTS: BotMentionItem[] = [];
const EMPTY_STICKERS: StickerItem[] = [];
const EMPTY_MEETING_BOTS: MeetingRoomParticipant[] = [];
const EMPTY_CONTACTS: ContactSummary[] = [];
const EMPTY_ACTIVITIES: BotActivityItem[] = [];
const EMPTY_MEETING_SESSIONS: MeetingRoomSessionSummary[] = [];
const EMPTY_MEETING_MESSAGES: MeetingRoomMessage[] = [];
const EMPTY_NEEDS_YOU: NeedsYouPayload[] = [];
const EMPTY_HISTORY: HomeHistoryItem[] = [];
const EMPTY_AUTOMATIONS: HomeAutomationItem[] = [];
const EMPTY_TIMELINE: BoardTimelineEvent[] = [];

function sameMessageItem(a: AgentMessage, b: AgentMessage): boolean {
  if (a === b) return true;
  if (
    a.id !== b.id ||
    a.role !== b.role ||
    a.text !== b.text ||
    a.thinking !== b.thinking ||
    a.thinkingDurationMs !== b.thinkingDurationMs ||
    a.isStreaming !== b.isStreaming ||
    a.isError !== b.isError ||
    a.stickerURL !== b.stickerURL ||
    a.quoteContext !== b.quoteContext ||
    a.delegatedBotName !== b.delegatedBotName ||
    a.delegatedModel !== b.delegatedModel ||
    (a.steps?.length ?? 0) !== (b.steps?.length ?? 0) ||
    (a.toolChips?.length ?? 0) !== (b.toolChips?.length ?? 0) ||
    (a.attachedDocuments?.length ?? 0) !== (b.attachedDocuments?.length ?? 0) ||
    a.briefing?.resolution !== b.briefing?.resolution ||
    a.needsYou?.status !== b.needsYou?.status ||
    a.needsYou?.answer !== b.needsYou?.answer
  ) {
    return false;
  }
  if (a.isStreaming || b.isStreaming) {
    return JSON.stringify(a.steps) === JSON.stringify(b.steps);
  }
  return true;
}

function reuseArray<T>(prev: T[] | undefined, next: T[] | undefined): T[] | undefined {
  if (prev === next) return prev;
  if (!prev || !next) return next;
  if (prev.length !== next.length) return next;
  return JSON.stringify(prev) === JSON.stringify(next) ? prev : next;
}

function reconcileMessages(prev: AgentMessage[], next: AgentMessage[]): AgentMessage[] {
  if (prev === next) return prev;
  if (prev.length === next.length) {
    let changed = false;
    const out = next.map((item, idx) => {
      if (sameMessageItem(prev[idx], item)) {
        return prev[idx];
      }
      changed = true;
      return item;
    });
    return changed ? out : prev;
  }
  const prevById = new Map<string, AgentMessage>();
  for (const m of prev) prevById.set(m.id, m);
  return next.map((item) => {
    const old = prevById.get(item.id);
    return old && sameMessageItem(old, item) ? old : item;
  });
}

function reconcileHostState(prev: HostState, next: HostState): HostState {
  if (prev === next) return prev;
  const messages = reconcileMessages(prev.messages, next.messages);
  const sessions = reuseArray(prev.sessions, next.sessions) ?? next.sessions;
  const contacts = reuseArray(prev.contacts, next.contacts);
  const availableModels = reuseArray(prev.availableModels, next.availableModels) ?? next.availableModels;
  const availableDocuments = reuseArray(prev.availableDocuments, next.availableDocuments);
  const availableBots = reuseArray(prev.availableBots, next.availableBots);
  const availableWorkspaces = reuseArray(prev.availableWorkspaces, next.availableWorkspaces) ?? next.availableWorkspaces;
  const contextSources = reuseArray(prev.contextSources, next.contextSources) ?? next.contextSources;
  const slashCommands = reuseArray(prev.slashCommands, next.slashCommands) ?? next.slashCommands;
  const stickerCatalog = reuseArray(prev.stickerCatalog, next.stickerCatalog);
  const botActivities = reuseArray(prev.botActivities, next.botActivities);
  const boardTimeline = reuseArray(prev.boardTimeline, next.boardTimeline);
  const meetingRoomSessions = reuseArray(prev.meetingRoomSessions, next.meetingRoomSessions);
  const meetingRoomMessages = reuseArray(prev.meetingRoomMessages, next.meetingRoomMessages);
  const meetingRoomBots = reuseArray(prev.meetingRoomBots, next.meetingRoomBots);
  const homeNeedsYou = reuseArray(prev.homeNeedsYou, next.homeNeedsYou);
  const homeHistory = reuseArray(prev.homeHistory, next.homeHistory);
  const homeAutomations = reuseArray(prev.homeAutomations, next.homeAutomations);
  const backgroundWorkers = reuseArray(prev.backgroundWorkers, next.backgroundWorkers);
  const homeStats =
    prev.homeStats && next.homeStats && JSON.stringify(prev.homeStats) === JSON.stringify(next.homeStats)
      ? prev.homeStats
      : next.homeStats;

  return {
    ...next,
    messages,
    sessions,
    contacts,
    availableModels,
    availableDocuments,
    availableBots,
    availableWorkspaces,
    contextSources,
    slashCommands,
    stickerCatalog,
    botActivities,
    boardTimeline,
    meetingRoomSessions,
    meetingRoomMessages,
    meetingRoomBots,
    homeNeedsYou,
    homeHistory,
    homeAutomations,
    backgroundWorkers,
    homeStats,
  };
}

const UserBubble = memo(function UserBubble({
  text,
  quoteContext,
  attachedDocuments,
  delegatedBotName,
  stickerURL,
  stickerCaption,
  userAvatarURL,
  locale,
  onOpenUserConfig,
  onPreviewSticker,
}: {
  text: string;
  quoteContext?: string;
  attachedDocuments?: string[];
  delegatedBotName?: string;
  stickerURL?: string | null;
  stickerCaption?: string | null;
  userAvatarURL?: string | null;
  locale: "zh" | "en";
  onOpenUserConfig: () => void;
  onPreviewSticker: (url: string, caption?: string | null) => void;
}) {
  const hasAttachments = Boolean((attachedDocuments && attachedDocuments.length > 0) || delegatedBotName);
  return (
    <div
      className="flex flex-col items-end gap-1.5 pl-10"
      style={{ animation: "fade-up 240ms cubic-bezier(0.23,1,0.32,1) both" }}
    >
      {hasAttachments && (
        <div className="flex max-w-[92%] flex-wrap justify-end gap-1.5">
          {attachedDocuments?.map((title, idx) => (
            <span
              key={`${title}-${idx}`}
              className="inline-flex h-7 max-w-[240px] items-center gap-1.5 rounded-[8px] bg-inset px-2.5 text-[13px] font-medium text-ink-2 shadow-hairline"
            >
              <svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.9" strokeLinecap="round" strokeLinejoin="round" className="shrink-0">
                <path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z" />
                <path d="M14 2v6h6M8 13h8M8 17h5" />
              </svg>
              <span className="truncate">{title}</span>
            </span>
          ))}
          {delegatedBotName && (
            <span className="inline-flex h-7 items-center gap-1.5 rounded-[8px] bg-accent-tint px-2.5 text-[13px] font-medium text-accent-ink">
              <span>@{delegatedBotName}</span>
            </span>
          )}
        </div>
      )}
      {quoteContext && (
        <div className="max-w-[85%] rounded-[9px] bg-inset px-3 py-1.5 text-[13px] leading-snug text-ink-2 shadow-hairline">
          <span className="line-clamp-2">{quoteContext}</span>
        </div>
      )}
      {text.trim().length > 0 && (
        <div className="max-w-[92%] select-text whitespace-pre-wrap break-words rounded-[13px] bg-field px-3.5 py-2.5 text-[14px] leading-relaxed text-ink shadow-hairline">
          {renderTextWithMentions(text, "subtle")}
        </div>
      )}
      {stickerURL && (
        <div className="flex items-start justify-end gap-2">
          <button
            type="button"
            onClick={() => onPreviewSticker(stickerURL, stickerCaption)}
            className="overflow-hidden rounded-[10px] transition-opacity hover:opacity-90"
          >
            <img
              src={stickerURL}
              alt={stickerCaption || "Sticker"}
              className="max-h-[144px] max-w-[144px] rounded-[10px] object-contain"
            />
          </button>
          <button
            type="button"
            onClick={onOpenUserConfig}
            title={locale === "zh" ? "配置个人头像" : "Configure profile"}
            className="flex size-8 shrink-0 cursor-pointer items-center justify-center overflow-hidden rounded-[8px] border border-line bg-surface transition-opacity hover:border-line-strong hover:opacity-90"
          >
            {userAvatarURL ? (
              <img src={userAvatarURL} alt="Me" className="size-full object-cover" />
            ) : (
              <span className="text-[12px] font-semibold text-ink-2">{locale === "zh" ? "我" : "Me"}</span>
            )}
          </button>
        </div>
      )}
    </div>
  );
});

const AssistantMessageBlock = memo(function AssistantMessageBlock({
  message,
  locale,
  botAvatarURL,
  botName,
  statusLabel,
  onRetry,
  onInsert,
  onOpenNote,
  onOpenBotConfig,
  onOpenDeliverable,
  onPreviewSticker,
  messageIndex = 0,
}: {
  message: AgentMessage;
  locale: "zh" | "en";
  botAvatarURL?: string | null;
  botName: string;
  statusLabel?: string;
  messageIndex?: number;
  onRetry?: () => void;
  onInsert?: (text: string) => void;
  onOpenNote?: (text: string) => void;
  onOpenBotConfig: (botId: string) => void;
  onOpenDeliverable: (deliverable: AutonomousDeliverable) => void;
  onPreviewSticker: (url: string, caption?: string | null) => void;
}) {
  const [copied, setCopied] = useState(false);
  const hasText = message.text.trim().length > 0;
  const hasThinking = Boolean(message.thinking && message.thinking.trim().length > 0);
  const hasSteps = Boolean(message.steps && message.steps.length > 0);
  const isWaitingForFirstOutput = Boolean(message.isStreaming) && !hasText && !hasThinking && !hasSteps;
  const isTraceWorking =
    Boolean(message.isStreaming) &&
    (!hasText || Boolean(message.steps?.some((s) => s.status === "running")));

  const handleCopy = () => {
    copyTextWithFallback(message.text);
    setCopied(true);
    setTimeout(() => setCopied(false), 1500);
  };

  return (
    <article className="min-w-0" style={{ animation: "fade-up 320ms cubic-bezier(0.23,1,0.32,1) both" }}>
      {message.delegatedBotName && (
        <div className="mb-1.5 flex items-center gap-2 text-[13px]">
          <span className="inline-flex h-6.5 items-center gap-1.5 rounded-[7px] bg-accent-tint px-2.5 font-medium text-accent-ink">
            <span className="size-1.5 rounded-full bg-accent" />
            {message.delegatedBotName}
          </span>
          {message.delegatedModel && (
            <span className="truncate text-[13px] text-ink-3">{message.delegatedModel}</span>
          )}
        </div>
      )}

      {isWaitingForFirstOutput ? (
        <div className="flex min-h-6 items-center">
          <LoadingState
            label={statusLabel || (locale === "zh" ? "正在思考" : "Thinking")}
            variant="Dots"
          />
        </div>
      ) : (
        <>
          {(hasThinking || hasSteps) && (
            <ThinkingState
              thinking={message.thinking}
              steps={message.steps}
              isWorking={isTraceWorking}
              durationMs={message.thinkingDurationMs}
              startedAtMs={message.createdAt}
              locale={locale}
              activeLabel={statusLabel}
            />
          )}

          {message.needsYou ? (
            <NeedsYouCard needsYou={message.needsYou} locale={locale} />
          ) : message.briefing ? (
            <BriefingCard
              messageId={message.id}
              briefing={message.briefing}
              locale={locale}
              index={messageIndex}
            />
          ) : hasText ? (
            <div className={message.isError ? "rounded-card bg-red-tint px-3.5 py-2.5 text-[13.5px] text-red" : ""}>
              <MarkdownProse
                markdown={message.text}
                isStreaming={Boolean(message.isStreaming)}
                locale={locale}
                onInsertCode={onInsert}
              />
            </div>
          ) : (
            message.isStreaming && (
              <div className="mt-1 flex min-h-6 items-center">
                <LoadingState
                  label={statusLabel || (locale === "zh" ? "正在整理回复" : "Drafting reply")}
                  variant="Drive"
                />
              </div>
            )
          )}

          {message.toolChips && message.toolChips.length > 0 && <ToolChips items={message.toolChips} />}

          {message.workReport && (
            <WorkReportCard
              report={message.workReport}
              locale={locale}
              onOpenDeliverable={onOpenDeliverable}
            />
          )}

          {message.stickerURL && (
            <div className="mt-2">
              <button
                type="button"
                onClick={() => message.stickerURL && onPreviewSticker(message.stickerURL, message.stickerCaption)}
                className="overflow-hidden rounded-[10px] transition-opacity hover:opacity-90"
              >
                <img
                  src={message.stickerURL}
                  alt={message.stickerCaption || "Sticker"}
                  className="max-h-[148px] max-w-[148px] rounded-[10px] object-contain"
                />
              </button>
            </div>
          )}

          {/* Quiet Beautiful UI action row (briefing cards carry their own actions, so no copy row) */}
          {!message.isStreaming && hasText && !message.isError && !message.briefing && !message.needsYou && (
            <div
              className="mt-2.5 flex items-center gap-1 text-ink-3"
              style={{ animation: "fade-in 240ms ease-out both" }}
            >
              <button
                type="button"
                onClick={handleCopy}
                title={copied ? (locale === "zh" ? "已复制" : "Copied") : locale === "zh" ? "复制全文" : "Copy"}
                className={`flex h-7 items-center gap-1.5 rounded-[7px] px-2 text-[13px] transition-colors duration-100 hover:bg-hover-2 ${
                  copied ? "text-green" : "text-ink-3 hover:text-ink-2"
                }`}
              >
                {copied ? (
                  <svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.4" strokeLinecap="round" strokeLinejoin="round">
                    <path d="M20 6L9 17l-5-5" />
                  </svg>
                ) : (
                  <svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round">
                    <rect x="9" y="9" width="12" height="12" rx="2.5" />
                    <path d="M5 15H4a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2h9a2 2 0 0 1 2 2v1" />
                  </svg>
                )}
                <span>{copied ? (locale === "zh" ? "已复制" : "Copied") : locale === "zh" ? "复制" : "Copy"}</span>
              </button>

              {onRetry && (
                <button
                  type="button"
                  onClick={onRetry}
                  title={locale === "zh" ? "重新生成" : "Retry"}
                  className="flex size-7 items-center justify-center rounded-[7px] transition-colors duration-100 hover:bg-hover-2 hover:text-ink-2"
                >
                  <svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round">
                    <path d="M21 12a9 9 0 1 1-2.64-6.36M21 3v6h-6" />
                  </svg>
                </button>
              )}

              {onInsert && (
                <button
                  type="button"
                  onClick={() => onInsert(message.text)}
                  title={locale === "zh" ? "插入到当前编辑器光标处" : "Insert at editor cursor"}
                  className="flex h-7 items-center gap-1.5 rounded-[7px] px-2 text-[13px] transition-colors duration-100 hover:bg-hover-2 hover:text-ink-2"
                >
                  <svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round">
                    <path d="M12 5v14M5 12l7 7 7-7" />
                  </svg>
                  <span>{locale === "zh" ? "插入" : "Insert"}</span>
                </button>
              )}

              {onOpenNote && (
                <button
                  type="button"
                  onClick={() => onOpenNote(message.text)}
                  title={locale === "zh" ? "存为新文档标签页" : "Save as new note tab"}
                  className="flex h-7 items-center gap-1.5 rounded-[7px] px-2 text-[13px] transition-colors duration-100 hover:bg-hover-2 hover:text-ink-2"
                >
                  <svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round">
                    <path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z" />
                    <path d="M14 2v6h6M12 18v-6M9 15h6" />
                  </svg>
                  <span>{locale === "zh" ? "存笔记" : "Note"}</span>
                </button>
              )}
            </div>
          )}
        </>
      )}
    </article>
  );
});

const ChatMessageList = memo(function ChatMessageList({
  messages,
  locale,
  isNews,
  isStreaming,
  streamingStatusLabel,
  errorMessage,
  userAvatarURL,
  botAvatarURL,
  botName,
  onRetry,
  onInsert,
  onOpenNote,
  onOpenGatewaySettings,
  onOpenBotConfig,
  onOpenDeliverable,
  onPreviewSticker,
}: {
  messages: AgentMessage[];
  locale: "zh" | "en";
  isNews: boolean;
  isStreaming: boolean;
  streamingStatusLabel?: string;
  errorMessage?: string | null;
  userAvatarURL?: string | null;
  botAvatarURL?: string | null;
  botName: string;
  onRetry: () => void;
  onInsert: (text: string) => void;
  onOpenNote: (text: string) => void;
  onOpenGatewaySettings: () => void;
  onOpenBotConfig: (botId: string) => void;
  onOpenDeliverable: (deliverable: AutonomousDeliverable) => void;
  onPreviewSticker: (url: string, caption?: string | null) => void;
}) {
  return (
    <>
      {messages.map((msg, idx) => {
        const isLastAssistant = msg.role === "assistant" && idx === messages.length - 1;
        const wrapClass = msg.isStreaming ? undefined : "bui-msg-turn";
        return msg.role === "user" ? (
          <div key={msg.id} className={wrapClass}>
            <UserBubble
              text={msg.text}
              quoteContext={msg.quoteContext}
              attachedDocuments={msg.attachedDocuments}
              delegatedBotName={msg.delegatedBotName}
              stickerURL={msg.stickerURL}
              stickerCaption={msg.stickerCaption}
              userAvatarURL={userAvatarURL}
              locale={locale}
              onOpenUserConfig={() => onOpenBotConfig("user")}
              onPreviewSticker={onPreviewSticker}
            />
          </div>
        ) : (
          <div key={msg.id} className={wrapClass}>
            <AssistantMessageBlock
              message={msg}
              locale={locale}
              botAvatarURL={botAvatarURL}
              botName={botName}
              statusLabel={isLastAssistant ? streamingStatusLabel : undefined}
              onRetry={isNews && isLastAssistant && !isStreaming ? onRetry : undefined}
              onInsert={isNews ? onInsert : undefined}
              onOpenNote={isNews ? onOpenNote : undefined}
              onOpenBotConfig={onOpenBotConfig}
              onOpenDeliverable={onOpenDeliverable}
              onPreviewSticker={onPreviewSticker}
              messageIndex={idx}
            />
          </div>
        );
      })}

      {errorMessage && (
        <div
          className="flex items-center gap-2.5 rounded-[10px] bg-surface px-3.5 py-2.5 text-[13px] text-ink-2 shadow-card"
          style={{ animation: "fade-up 200ms ease-out both" }}
        >
          <span className="size-1.5 shrink-0 rounded-full bg-orange" />
          <span className="min-w-0 flex-1 break-words">{errorMessage}</span>
          <button
            type="button"
            onClick={onOpenGatewaySettings}
            className="shrink-0 font-medium text-accent-ink hover:underline"
          >
            {locale === "zh" ? "去设置" : "Settings"}
          </button>
        </div>
      )}
    </>
  );
});

declare global {
  interface Window {
    CotAgentBridge?: {
      setState: (next: HostState) => void;
      setTheme: (isDark: boolean) => void;
      patchStreaming: (patch: StreamPatch) => void;
      injectDraft: (text: string, quote?: string | null) => void;
      focusComposer: () => void;
      selectTab: (tab: SidebarTab) => void;
    };
  }
}

export default function App() {
  const [state, setState] = useState<HostState>(DEFAULT_STATE);
  const [sidebarCollapsed, setSidebarCollapsed] = useState(false);
  const [sidebarTab, setSidebarTab] = useState<SidebarTab>("messages");
  const [boardFilter, setBoardFilter] = useState<BoardFilter>("all");
  const [membersDrawerOpen, setMembersDrawerOpen] = useState(false);
  const [membersDrawerFocus, setMembersDrawerFocus] = useState<"members" | "invite">("members");
  const mainView: "chat" | "board" | "home" =
    sidebarTab === "board" ? "board" : sidebarTab === "home" ? "home" : "chat";
  const [moreMenuOpen, setMoreMenuOpen] = useState(false);
  const [confirmDeleteAllBotSessions, setConfirmDeleteAllBotSessions] = useState(false);
  const [createGroupOpen, setCreateGroupOpen] = useState(false);
  const [confirmDissolveGroup, setConfirmDissolveGroup] = useState(false);
  const [lightboxSticker, setLightboxSticker] = useState<{ url: string; caption?: string | null } | null>(null);
  const [localQuote, setLocalQuote] = useState<string | null>(null);
  const [revealStage, setRevealStage] = useState(4);
  const [composerH, setComposerH] = useState(118);
  const [showScrollPill, setShowScrollPill] = useState(false);
  const moreMenuRef = useRef<HTMLDivElement>(null);

  const scrollRef = useRef<HTMLDivElement>(null);
  const composerRef = useRef<HTMLDivElement>(null);
  const promptBarRef = useRef<PromptBarHandle>(null);
  const pendingPatchRef = useRef<StreamPatch | null>(null);
  const patchRafRef = useRef<number | null>(null);

  const effectiveQuote = localQuote ?? state.quotedExcerpt ?? null;
  const hasMessages = state.messages.length > 0;

  const applyThemeClass = useCallback((isDark: boolean, pageHex?: string | null, canvasHex?: string | null) => {
    const root = document.documentElement;
    const themeChanged = root.classList.contains("dark") !== isDark;
    if (themeChanged) {
      root.classList.add("theme-switching");
      root.classList.toggle("dark", isDark);
    }
    if (pageHex) root.style.setProperty("--page", pageHex);
    else root.style.removeProperty("--page");
    if (canvasHex) root.style.setProperty("--canvas", canvasHex);
    else root.style.removeProperty("--canvas");
    if (themeChanged) {
      requestAnimationFrame(() => {
        root.classList.remove("theme-switching");
      });
    }
  }, []);

  useEffect(() => {
    applyThemeClass(state.isDark, state.themePageHex, state.themeCanvasHex);
  }, [state.isDark, state.themePageHex, state.themeCanvasHex, applyThemeClass]);

  useEffect(() => {
    const flushPendingPatch = () => {
      patchRafRef.current = null;
      const patch = pendingPatchRef.current;
      if (!patch) return;
      pendingPatchRef.current = null;
      setState((prev) => {
        const idx = prev.messages.findIndex((m) => m.id === patch.messageId);
        if (idx === -1) {
          return {
            ...prev,
            isStreaming: true,
            streamingStatusLabel: patch.statusLabel ?? prev.streamingStatusLabel,
            messages: [
              ...prev.messages,
              {
                id: patch.messageId,
                role: "assistant",
                text: patch.text ?? "",
                thinking: patch.thinking ?? "",
                thinkingDurationMs: patch.thinkingDurationMs,
                steps: patch.steps ?? [],
                isStreaming: true,
                createdAt: Date.now(),
              },
            ],
          };
        }
        const nextMsgs = prev.messages.slice();
        const cur = nextMsgs[idx];
        nextMsgs[idx] = {
          ...cur,
          text: patch.text !== undefined ? patch.text : cur.text,
          thinking: patch.thinking !== undefined ? patch.thinking : cur.thinking,
          thinkingDurationMs:
            patch.thinkingDurationMs !== undefined ? patch.thinkingDurationMs : cur.thinkingDurationMs,
          steps: patch.steps !== undefined ? patch.steps : cur.steps,
          isStreaming: true,
        };
        return {
          ...prev,
          isStreaming: true,
          streamingStatusLabel: patch.statusLabel ?? prev.streamingStatusLabel,
          messages: nextMsgs,
        };
      });
    };

    window.CotAgentBridge = {
      setState: (next: HostState) => {
        pendingPatchRef.current = null;
        if (patchRafRef.current !== null) {
          cancelAnimationFrame(patchRafRef.current);
          patchRafRef.current = null;
        }
        applyThemeClass(next.isDark, next.themePageHex, next.themeCanvasHex);
        setState((prev) => reconcileHostState(prev, next));
        if (next.quotedExcerpt !== undefined && next.quotedExcerpt !== null) {
          setLocalQuote(next.quotedExcerpt);
        }
      },
      setTheme: (isDark: boolean) => {
        applyThemeClass(isDark, state.themePageHex, state.themeCanvasHex);
        setState((prev) => (prev.isDark === isDark ? prev : { ...prev, isDark }));
      },
      patchStreaming: (patch: StreamPatch) => {
        const prevPending = pendingPatchRef.current;
        if (prevPending && prevPending.messageId === patch.messageId) {
          pendingPatchRef.current = {
            messageId: patch.messageId,
            text: patch.text !== undefined ? patch.text : prevPending.text,
            thinking: patch.thinking !== undefined ? patch.thinking : prevPending.thinking,
            thinkingDurationMs:
              patch.thinkingDurationMs !== undefined ? patch.thinkingDurationMs : prevPending.thinkingDurationMs,
            steps: patch.steps !== undefined ? patch.steps : prevPending.steps,
            statusLabel: patch.statusLabel !== undefined ? patch.statusLabel : prevPending.statusLabel,
          };
        } else {
          pendingPatchRef.current = patch;
        }
        if (patchRafRef.current === null) {
          patchRafRef.current = requestAnimationFrame(flushPendingPatch);
        }
      },
      injectDraft: (text: string, quote?: string | null) => {
        if (quote !== undefined) setLocalQuote(quote);
        if (text) promptBarRef.current?.setDraft(text);
        else promptBarRef.current?.focus();
      },
      focusComposer: () => {
        promptBarRef.current?.focus();
      },
      selectTab: (tab) => {
        if (SIDEBAR_TABS.includes(tab)) setSidebarTab(tab);
      },
    };

    postToNative("ready");
    return () => {
      if (patchRafRef.current !== null) {
        cancelAnimationFrame(patchRafRef.current);
        patchRafRef.current = null;
      }
      pendingPatchRef.current = null;
      delete window.CotAgentBridge;
    };
  }, [applyThemeClass]);

  useEffect(() => {
    if (hasMessages) return;
    setRevealStage(0);
    const timers = [
      setTimeout(() => setRevealStage(1), 45),
      setTimeout(() => setRevealStage(2), 130),
      setTimeout(() => setRevealStage(3), 210),
      setTimeout(() => setRevealStage(4), 290),
    ];
    return () => timers.forEach(clearTimeout);
  }, [hasMessages, state.activeSessionID, state.articleTitle]);

  useEffect(() => {
    const el = composerRef.current;
    if (!el) return;
    let rafId = 0;
    const measure = () => {
      cancelAnimationFrame(rafId);
      rafId = requestAnimationFrame(() => {
        const nextH = el.offsetHeight;
        setComposerH((prev) => (prev === nextH ? prev : nextH));
      });
    };
    measure();
    const ro = new ResizeObserver(measure);
    ro.observe(el);
    return () => {
      cancelAnimationFrame(rafId);
      ro.disconnect();
    };
  }, [hasMessages, effectiveQuote, state.mode]);

  useEffect(() => {
    if (!hasMessages || mainView !== "chat") {
      setShowScrollPill(false);
      return;
    }
    const el = scrollRef.current;
    const content = el?.firstElementChild;
    if (!el || !content) return;

    let stick = true;
    let raf = 0;
    let scrollRaf = 0;
    const onScroll = () => {
      const dist = el.scrollHeight - el.scrollTop - el.clientHeight;
      stick = dist < 110;
      const away = dist > 140;
      if (scrollRaf === 0) {
        scrollRaf = requestAnimationFrame(() => {
          scrollRaf = 0;
          setShowScrollPill((prev) => (prev === away ? prev : away));
        });
      }
    };
    const pin = () => {
      if (!stick) return;
      cancelAnimationFrame(raf);
      raf = requestAnimationFrame(() => {
        const target = el.scrollHeight - el.clientHeight;
        if (Math.abs(el.scrollTop - target) > 1) {
          el.scrollTop = el.scrollHeight;
        }
      });
    };

    el.addEventListener("scroll", onScroll, { passive: true });
    const resize = new ResizeObserver(pin);
    resize.observe(content);
    pin();

    return () => {
      el.removeEventListener("scroll", onScroll);
      resize.disconnect();
      cancelAnimationFrame(raf);
      cancelAnimationFrame(scrollRaf);
    };
  }, [hasMessages, state.activeSessionID, mainView]);

  const handleSend = useCallback((text: string, documents: AttachedDocumentRef[] = [], botId: string | null = null, stickerId: string | null = null) => {
    const quote = effectiveQuote;
    setLocalQuote(null);
    postToNative("send", {
      text,
      quote: quote ?? "",
      documents,
      botId: botId ?? "",
      stickerId: stickerId ?? "",
    });
  }, [effectiveQuote]);

  const handleToggleCollapse = useCallback(() => {
    setSidebarCollapsed((v) => !v);
  }, []);

  const handleNewChat = useCallback((workspaceID?: string | null, workspacePath?: string | null) => {
    postToNative("newSession", {
      workspaceId: workspaceID ?? "",
      workspacePath: workspacePath ?? "",
    });
  }, []);

  const handleCreateWorkspace = useCallback((name: string) => {
    postToNative("createWorkspace", { name, startSession: true });
  }, []);

  const handleRenameWorkspace = useCallback((id: string, name: string) => {
    postToNative("renameWorkspace", { id, name });
  }, []);

  const handleDeleteWorkspace = useCallback((id: string) => {
    postToNative("deleteWorkspace", { id });
  }, []);

  const handleChooseWorkspaceFolder = useCallback((workspaceId: string) => {
    postToNative("chooseWorkspaceFolderForWorkspace", { workspaceId });
  }, []);

  const handleUnlinkWorkspaceFolder = useCallback((id: string) => {
    postToNative("updateWorkspaceFolder", { id, folderPath: "" });
  }, []);

  const handleReorderWorkspaces = useCallback((orderedIds: string[]) => {
    postToNative("reorderWorkspaces", { orderedIds });
  }, []);

  const handleMoveSession = useCallback(
    (sessionId: string, targetWorkspaceId: string | null, orderedSessionIds: string[], isPinned?: boolean) => {
      postToNative("moveSession", {
        sessionId,
        targetWorkspaceId: targetWorkspaceId ?? "",
        orderedSessionIds,
        ...(isPinned !== undefined ? { isPinned } : {}),
      });
    },
    [],
  );

  const handleSelectSession = useCallback((id: string) => {
    setSidebarTab("messages");
    postToNative("selectSession", { id });
  }, []);

  const handleDeleteSession = useCallback((id: string) => {
    postToNative("deleteSession", { id });
  }, []);

  const handleOpenBotSettings = useCallback(() => {
    postToNative("openSettings", { target: "bot" });
  }, []);

  const handleOpenBotConfig = useCallback((botId: string) => {
    postToNative("openBotConfig", { botId });
  }, []);

  const handleRefreshStickers = useCallback(() => {
    postToNative("refreshStickers");
  }, []);

  const handleAbort = useCallback(() => {
    postToNative("abort");
  }, []);

  const handleClearQuote = useCallback(() => {
    setLocalQuote(null);
    postToNative("clearQuote");
  }, []);

  const handleSelectEffort = useCallback((effort: EffortLevel) => {
    postToNative("selectEffort", { effort });
  }, []);

  const handleOpenGatewaySettings = useCallback(() => {
    postToNative("openSettings", { target: "gateway" });
  }, []);

  const handleMeetingSend = useCallback((text: string, botId?: string | null, stickerId?: string | null) => {
    postToNative("sendMeetingPrompt", { text, botId: botId ?? "", stickerId: stickerId ?? "" });
  }, []);

  const handleUploadSticker = useCallback(() => {
    postToNative("uploadSticker");
  }, []);

  const handleToggleFavoriteSticker = useCallback((id: string) => {
    postToNative("toggleFavoriteSticker", { id });
  }, []);

  const handleSearchOnlineStickers = useCallback((query: string) => {
    postToNative("searchOnlineStickers", { query });
  }, []);

  const handleMeetingAbort = useCallback(() => {
    postToNative("abortMeetingRoom");
  }, []);

  const handleSelectModel = useCallback((model: HostState["availableModels"][number]) => {
    postToNative("selectModel", { model });
  }, []);

  const handleRetry = useCallback(() => {
    postToNative("retry");
  }, []);

  const handleInsertToEditor = useCallback((text: string) => {
    postToNative("insertToEditor", { text });
  }, []);

  const handleOpenNewDocument = useCallback((text: string) => {
    postToNative("openNewDocument", { text });
  }, []);

  const isNews = state.mode === "news";
  const isMeetingRoom = !isNews && Boolean(state.meetingRoomActive);
  const showSidebar = !isNews && state.showSidebar !== false;
  const activeSession = state.sessions.find((s) => s.id === state.activeSessionID);
  const activeBotID = state.activeBotID || activeSession?.botID || "butler";
  const contacts = state.contacts ?? EMPTY_CONTACTS;
  const activeContact = contacts.find((c) => c.id === activeBotID);
  const totalUnread = state.totalUnread ?? contacts.reduce((sum, c) => sum + c.unreadCount, 0);
  const availableDocuments = state.availableDocuments ?? EMPTY_DOCUMENTS;
  const availableBots = state.availableBots ?? EMPTY_BOTS;
  const meetingParticipants = state.meetingRoomBots ?? EMPTY_MEETING_BOTS;
  const activeMeetingParticipants = meetingParticipants.filter((p) => p.isSelected !== false);
  const meetingSessions = state.meetingRoomSessions ?? EMPTY_MEETING_SESSIONS;
  const activeMeetingGroup = meetingSessions.find((s) => s.id === state.activeMeetingSessionID);
  const botActivities = state.botActivities ?? EMPTY_ACTIVITIES;
  const inProgressActivities = useMemo(
    () => botActivities.filter((bot) => bot.status === "working"),
    [botActivities],
  );

  useEffect(() => {
    setConfirmDissolveGroup(false);
    setConfirmDeleteAllBotSessions(false);
    setMoreMenuOpen(false);
    if (!isMeetingRoom) {
      setMembersDrawerOpen(false);
    }
  }, [isMeetingRoom, state.activeMeetingSessionID, state.activeSessionID, activeBotID, mainView]);

  useEffect(() => {
    if (!moreMenuOpen) return;
    const handleOutside = (e: MouseEvent) => {
      if (moreMenuRef.current && !moreMenuRef.current.contains(e.target as Node)) {
        setMoreMenuOpen(false);
        setConfirmDeleteAllBotSessions(false);
        setConfirmDissolveGroup(false);
      }
    };
    document.addEventListener("mousedown", handleOutside);
    return () => document.removeEventListener("mousedown", handleOutside);
  }, [moreMenuOpen]);

  const handleOpenDeliverable = useCallback((d: AutonomousDeliverable) => {
    postToNative("openDeliverable", { kind: d.kind, targetId: d.targetID, title: d.title });
  }, []);

  const handleSelectBoardFilter = useCallback((filter: BoardFilter) => {
    setBoardFilter(filter);
    setSidebarTab("board");
  }, []);

  const handleOpenDirectChat = useCallback((botId: string) => {
    setSidebarTab("messages");
    postToNative("openDirectChat", { botId });
  }, []);

  const handleNewBotSession = useCallback((botId: string) => {
    setSidebarTab("messages");
    postToNative("newBotSession", { botId });
  }, []);

  const handleDeleteBotHistory = useCallback((botId: string) => {
    postToNative("deleteBotHistory", { botId });
  }, []);

  const handleOpenNewGroup = useCallback(() => {
    setCreateGroupOpen(true);
  }, []);

  const handleSelectMeetingSession = useCallback((id: string) => {
    setSidebarTab("messages");
    postToNative("selectMeetingSession", { id });
  }, []);

  const handleTogglePinMeetingSession = useCallback((id: string) => {
    postToNative("togglePinMeetingSession", { id });
  }, []);

  const handleDissolveMeetingSession = useCallback((id: string) => {
    postToNative("dissolveMeetingSession", { id });
  }, []);

  const handleOpenCreateBotSheet = useCallback(() => {
    postToNative("openCreateBotSheet");
  }, []);

  const handleOpenHome = useCallback(() => {
    setSidebarTab("home");
  }, []);

  const handlePreviewSticker = useCallback((url: string, caption?: string | null) => {
    setLightboxSticker({ url, caption });
  }, []);

  const handleToggleMeetingParticipant = useCallback((botId: string) => {
    postToNative("toggleMeetingParticipant", { botId });
  }, []);

  const handleCloseMembersDrawer = useCallback(() => {
    setMembersDrawerOpen(false);
  }, []);

  const handleDissolveActiveMeeting = useCallback(() => {
    if (state.activeMeetingSessionID) {
      postToNative("dissolveMeetingSession", { id: state.activeMeetingSessionID });
    }
  }, [state.activeMeetingSessionID]);

  const pendingNeedsYouCount = (state.homeNeedsYou ?? []).filter(
    (item) => (item.status ?? "pending") === "pending",
  ).length;
  const activeContactName = activeContact?.name || state.botName;
  const butlerEmptyHeading =
    activeSession?.workspaceName && activeSession.workspaceName !== activeContactName
      ? state.locale === "zh"
        ? `在「${activeSession.workspaceName}」中提问`
        : `Ask in ${activeSession.workspaceName}`
      : activeContactName;

  return (
    <main className="flex h-full w-full overflow-hidden bg-page text-ink">
      {showSidebar && (
        <IMSidebar
          contacts={contacts}
          sessions={state.sessions}
          activeBotID={activeBotID}
          activeSessionID={state.activeSessionID}
          totalUnread={totalUnread}
          collapsed={sidebarCollapsed}
          locale={state.locale}
          sidebarTab={sidebarTab}
          boardFilter={boardFilter}
          botActivities={botActivities}
          meetingRoomActive={isMeetingRoom}
          meetingRoomIsConvening={Boolean(state.meetingRoomIsConvening)}
          meetingRoomSessions={meetingSessions}
          activeMeetingSessionID={state.activeMeetingSessionID ?? ""}
          homeNeedsYouCount={pendingNeedsYouCount}
          onToggleCollapse={handleToggleCollapse}
          onSelectSidebarTab={setSidebarTab}
          onSelectBoardFilter={handleSelectBoardFilter}
          onOpenDirectChat={handleOpenDirectChat}
          onSelectSession={handleSelectSession}
          onNewBotSession={handleNewBotSession}
          onDeleteSession={handleDeleteSession}
          onDeleteBotHistory={handleDeleteBotHistory}
          onNewGroup={handleOpenNewGroup}
          onSelectMeetingSession={handleSelectMeetingSession}
          onTogglePinMeetingSession={handleTogglePinMeetingSession}
          onDissolveMeetingSession={handleDissolveMeetingSession}
          onOpenCreateBotSheet={handleOpenCreateBotSheet}
          onOpenSettings={handleOpenBotSettings}
        />
      )}

      {/* Main chat surface */}
      <section
        className="relative flex min-w-0 flex-1 flex-col overflow-hidden bg-page"
        style={{ contain: "layout paint" }}
      >
        {/* Clean aligned Apple-native top header bar */}
        <header
          className={`flex shrink-0 items-center justify-between gap-2 border-b border-line bg-page/90 px-4 ${
            isNews ? "h-10" : "h-12"
          }`}
        >
          <div className="flex min-w-0 items-center gap-2.5">
            {isNews ? (
              <span className="truncate text-[13px] font-medium tracking-tight text-ink-2">
                {state.locale === "zh" ? "AI" : "AI"}
              </span>
            ) : mainView === "board" ? (
              <span className="truncate text-[14px] font-semibold text-ink">
                {state.locale === "zh" ? "Bot 看板" : "Bot Board"}
              </span>
            ) : mainView === "home" ? (
              <>
                <span className="flex size-6 shrink-0 items-center justify-center rounded-[6px] bg-inset text-ink-2 shadow-hairline">
                  <svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.9" strokeLinecap="round" strokeLinejoin="round">
                    <rect x="3" y="3" width="8" height="8" rx="2" />
                    <rect x="13" y="3" width="8" height="5" rx="1.8" />
                    <rect x="13" y="11" width="8" height="10" rx="2" />
                    <rect x="3" y="14" width="8" height="7" rx="1.8" />
                  </svg>
                </span>
                <span className="truncate text-[14px] font-semibold text-ink">
                  {state.locale === "zh" ? "总管主页" : "Butler Home"}
                </span>
                {pendingNeedsYouCount > 0 && (
                  <span className="hidden text-[12px] text-ink-3 tabular-nums sm:inline">
                    · {state.locale === "zh" ? `${pendingNeedsYouCount} 项待拍板` : `${pendingNeedsYouCount} pending`}
                  </span>
                )}
              </>
            ) : isMeetingRoom ? (
              <>
                <span className="truncate text-[14px] font-semibold text-ink">
                  {activeMeetingGroup?.title || (state.locale === "zh" ? "群聊" : "Group Chat")}
                </span>
                <span className="shrink-0 rounded-[5px] bg-inset px-1.5 py-0.5 text-[11px] font-medium text-ink-3">
                  {state.locale === "zh" ? "群主：我" : "Owner"}
                </span>
              </>
            ) : (
              <>
                {activeContact?.avatarURL ? (
                  <img
                    src={activeContact.avatarURL}
                    alt={activeContact.name}
                    className="size-6 shrink-0 rounded-[6px] object-cover"
                  />
                ) : (
                  <span
                    className="flex size-6 shrink-0 items-center justify-center rounded-[6px] text-[11px] font-semibold"
                    style={{
                      backgroundColor: `${activeContact?.accentHex ?? "#2563EB"}22`,
                      color: activeContact?.accentHex ?? "var(--accent)",
                    }}
                  >
                    {(activeContact?.name || state.botName).slice(0, 1)}
                  </span>
                )}
                <span className="truncate text-[14px] font-semibold text-ink">
                  {activeContact?.name || state.botName}
                </span>
                {activeSession?.title &&
                activeSession.title !== (activeContact?.name || state.botName) ? (
                  <span className="hidden max-w-[200px] truncate text-[12px] text-ink-3 sm:inline">
                    · {activeSession.title}
                  </span>
                ) : state.selectedModelTitle ? (
                  <span className="hidden max-w-[200px] truncate text-[12px] text-ink-3 sm:inline">
                    · {state.selectedModelTitle}
                  </span>
                ) : null}
              </>
            )}
          </div>

          <div className="flex shrink-0 items-center gap-1">
            {!isNews && !isMeetingRoom && mainView !== "board" && (
              <>
                <div
                  role="tablist"
                  aria-label={state.locale === "zh" ? "视图切换" : "View switch"}
                  className="flex items-center rounded-[8px] bg-inset p-[2.5px] shadow-hairline"
                >
                  <button
                    type="button"
                    role="tab"
                    aria-selected={mainView === "chat"}
                    onClick={() => setSidebarTab("messages")}
                    className={`flex h-6 items-center gap-1.5 rounded-[6px] px-2.5 text-[12px] font-medium transition-colors ${
                      mainView === "chat" ? "bg-surface text-ink shadow-hairline" : "text-ink-3 hover:text-ink"
                    }`}
                  >
                    <svg width="12" height="12" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round">
                      <path d="M21 12a8.5 8.5 0 0 1-12.3 7.6L4 21l1.4-4.5A8.5 8.5 0 1 1 21 12z" />
                    </svg>
                    <span>{state.locale === "zh" ? "会话" : "Chat"}</span>
                  </button>
                  <button
                    type="button"
                    role="tab"
                    aria-selected={mainView === "home"}
                    onClick={handleOpenHome}
                    className={`flex h-6 items-center gap-1.5 rounded-[6px] px-2.5 text-[12px] font-medium transition-colors ${
                      mainView === "home" ? "bg-surface text-ink shadow-hairline" : "text-ink-3 hover:text-ink"
                    }`}
                  >
                    <svg width="12" height="12" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round">
                      <rect x="3" y="3" width="8" height="8" rx="2" />
                      <rect x="13" y="3" width="8" height="5" rx="1.8" />
                      <rect x="13" y="11" width="8" height="10" rx="2" />
                      <rect x="3" y="14" width="8" height="7" rx="1.8" />
                    </svg>
                    <span>{state.locale === "zh" ? "主页" : "Home"}</span>
                    {pendingNeedsYouCount > 0 && (
                      <span className="size-1.5 rounded-full bg-accent" />
                    )}
                  </button>
                </div>
                <span className="mx-1 h-3.5 w-px bg-line" />
              </>
            )}
            {!isNews && mainView === "chat" && isMeetingRoom && (
              <>
                <button
                  type="button"
                  data-members-toggle
                  onClick={() => {
                    if (membersDrawerOpen && membersDrawerFocus === "invite") {
                      setMembersDrawerOpen(false);
                    } else {
                      setMembersDrawerFocus("invite");
                      setMembersDrawerOpen(true);
                    }
                  }}
                  title={state.locale === "zh" ? "拉 Bot 进群" : "Invite Bots"}
                  className={`flex h-8 items-center gap-1 rounded-[7px] px-2 text-[12px] font-medium transition-colors duration-100 ${
                    membersDrawerOpen && membersDrawerFocus === "invite"
                      ? "bg-hover-2 text-ink"
                      : "text-ink-2 hover:bg-hover hover:text-ink"
                  }`}
                >
                  <span>+ {state.locale === "zh" ? "拉人" : "Invite"}</span>
                </button>
                <button
                  type="button"
                  data-members-toggle
                  onClick={() => {
                    if (membersDrawerOpen && membersDrawerFocus === "members") {
                      setMembersDrawerOpen(false);
                    } else {
                      setMembersDrawerFocus("members");
                      setMembersDrawerOpen(true);
                    }
                  }}
                  title={state.locale === "zh" ? "群成员管理" : "Members"}
                  className={`flex h-8 items-center gap-1.5 rounded-[7px] px-2 text-[12.5px] font-medium transition-colors duration-100 ${
                    membersDrawerOpen && membersDrawerFocus === "members"
                      ? "bg-hover-2 text-ink"
                      : "text-ink-2 hover:bg-hover hover:text-ink"
                  }`}
                >
                  <span className="flex items-center -space-x-1.5">
                    {activeMeetingParticipants.slice(0, 4).map((bot) => {
                      const isActiveBot = bot.status === "thinking" || bot.status === "speaking";
                      return (
                        <span
                          key={bot.id}
                          className="relative flex size-5 items-center justify-center overflow-hidden rounded-[5px] bg-surface ring-[1.5px] ring-page"
                          style={
                            !bot.avatarURL
                              ? { backgroundColor: `${bot.accentHex}24`, color: bot.accentHex }
                              : isActiveBot
                                ? { boxShadow: `0 0 0 1.5px ${bot.accentHex || "var(--accent)"}` }
                                : undefined
                          }
                        >
                          {bot.avatarURL ? (
                            <img src={bot.avatarURL} alt={bot.name} className="size-full object-cover" />
                          ) : (
                            <span className="text-[10px] font-semibold">{bot.name.slice(0, 1)}</span>
                          )}
                        </span>
                      );
                    })}
                  </span>
                  <span className="tabular-nums">{activeMeetingParticipants.length}</span>
                </button>
              </>
            )}

            {!isNews && mainView === "chat" && (
              <div ref={moreMenuRef} className="relative">
                <button
                  type="button"
                  onClick={() => setMoreMenuOpen((v) => !v)}
                  title={state.locale === "zh" ? "更多操作" : "More"}
                  aria-label={state.locale === "zh" ? "更多操作" : "More"}
                  className={`flex size-8 items-center justify-center rounded-[7px] transition-colors duration-100 ${
                    moreMenuOpen
                      ? "bg-hover-2 text-ink"
                      : "text-ink-3 hover:bg-hover hover:text-ink"
                  }`}
                >
                  <svg width="15" height="15" viewBox="0 0 24 24" fill="currentColor">
                    <circle cx="5" cy="12" r="1.8" />
                    <circle cx="12" cy="12" r="1.8" />
                    <circle cx="19" cy="12" r="1.8" />
                  </svg>
                </button>

                {moreMenuOpen && (
                  <div className="absolute right-0 top-full z-40 mt-1.5 w-[176px] overflow-hidden rounded-[10px] border border-line-2 bg-surface py-1 shadow-overlay">
                    {!isMeetingRoom ? (
                      <>
                        <button
                          type="button"
                          onClick={() => {
                            setMoreMenuOpen(false);
                            postToNative("newBotSession", { botId: activeBotID });
                          }}
                          className="flex w-full items-center px-3 py-1.5 text-left text-[12.5px] text-ink-2 transition-colors hover:bg-hover hover:text-ink"
                        >
                          {state.locale === "zh" ? "新建会话" : "New Session"}
                        </button>
                        <button
                          type="button"
                          onClick={() => {
                            setMoreMenuOpen(false);
                            postToNative("chooseWorkspaceFolder", {
                              sessionId: state.activeSessionID,
                              createNew: false,
                            });
                          }}
                          className="flex w-full items-center justify-between px-3 py-1.5 text-left text-[12.5px] text-ink-2 transition-colors hover:bg-hover hover:text-ink"
                        >
                          <span>{state.locale === "zh" ? "绑定目录" : "Link Folder"}</span>
                          {activeSession?.workspacePath && (
                            <span className="size-1.5 rounded-full bg-green" />
                          )}
                        </button>
                        {hasMessages && !state.isStreaming && (
                          <button
                            type="button"
                            onClick={() => {
                              setMoreMenuOpen(false);
                              postToNative("clearChat");
                            }}
                            className="flex w-full items-center px-3 py-1.5 text-left text-[12.5px] text-ink-2 transition-colors hover:bg-hover hover:text-ink"
                          >
                            {state.locale === "zh" ? "清空当前会话" : "Clear Session"}
                          </button>
                        )}
                        <div className="my-1 h-px bg-line" />
                        {confirmDeleteAllBotSessions ? (
                          <button
                            type="button"
                            onClick={() => {
                              setConfirmDeleteAllBotSessions(false);
                              setMoreMenuOpen(false);
                              postToNative("deleteBotHistory", { botId: activeBotID });
                            }}
                            className="flex w-full items-center px-3 py-1.5 text-left text-[12.5px] font-medium text-red transition-colors hover:bg-red-tint"
                          >
                            {state.locale === "zh" ? "确认删除全部会话" : "Confirm Delete All"}
                          </button>
                        ) : (
                          <button
                            type="button"
                            onClick={() => setConfirmDeleteAllBotSessions(true)}
                            className="flex w-full items-center px-3 py-1.5 text-left text-[12.5px] text-ink-3 transition-colors hover:bg-red-tint hover:text-red"
                          >
                            {state.locale === "zh" ? "删除全部会话" : "Delete All Sessions"}
                          </button>
                        )}
                        <button
                          type="button"
                          onClick={() => {
                            setMoreMenuOpen(false);
                            handleOpenBotSettings();
                          }}
                          className="flex w-full items-center px-3 py-1.5 text-left text-[12.5px] text-ink-2 transition-colors hover:bg-hover hover:text-ink"
                        >
                          {state.locale === "zh" ? "Bot 设置" : "Bot Settings"}
                        </button>
                      </>
                    ) : (
                      <>
                        {(state.meetingRoomMessages?.length ?? 0) > 0 && !state.meetingRoomIsConvening && (
                          <button
                            type="button"
                            onClick={() => {
                              setMoreMenuOpen(false);
                              postToNative("clearMeetingRoom");
                            }}
                            className="flex w-full items-center px-3 py-1.5 text-left text-[12.5px] text-ink-2 transition-colors hover:bg-hover hover:text-ink"
                          >
                            {state.locale === "zh" ? "清空记录" : "Clear Messages"}
                          </button>
                        )}
                        {state.activeMeetingSessionID && (
                          confirmDissolveGroup ? (
                            <button
                              type="button"
                              onClick={() => {
                                setConfirmDissolveGroup(false);
                                setMoreMenuOpen(false);
                                postToNative("dissolveMeetingSession", {
                                  id: state.activeMeetingSessionID,
                                });
                              }}
                              className="flex w-full items-center px-3 py-1.5 text-left text-[12.5px] font-medium text-red transition-colors hover:bg-red-tint"
                            >
                              {state.locale === "zh" ? "确认解散群聊" : "Confirm Dissolve"}
                            </button>
                          ) : (
                            <button
                              type="button"
                              onClick={() => setConfirmDissolveGroup(true)}
                              className="flex w-full items-center px-3 py-1.5 text-left text-[12.5px] text-ink-3 transition-colors hover:bg-red-tint hover:text-red"
                            >
                              {state.locale === "zh" ? "解散群聊" : "Dissolve Group"}
                            </button>
                          )
                        )}
                      </>
                    )}
                  </div>
                )}
              </div>
            )}

            {isNews && hasMessages && !state.isStreaming && (
              <>
                <button
                  type="button"
                  onClick={() => postToNative("quickAction", { action: "saveThreadAsNote" })}
                  title={state.locale === "zh" ? "把当前讨论整理存入编辑器新标签" : "Save thread to editor note"}
                  className="flex h-7.5 items-center gap-1.5 rounded-[7px] px-2.5 text-[13px] font-medium text-ink-2 transition-colors duration-100 hover:bg-hover hover:text-ink"
                >
                  <svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.9" strokeLinecap="round" strokeLinejoin="round">
                    <path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z" />
                    <path d="M14 2v6h6M12 18v-6M9 15h6" />
                  </svg>
                  {state.locale === "zh" ? "存笔记" : "Save"}
                </button>
                <button
                  type="button"
                  onClick={() => postToNative("clearChat")}
                  title={state.locale === "zh" ? "清空当前对话" : "Clear chat"}
                  className="flex h-7.5 items-center rounded-[7px] px-2.5 text-[13px] font-medium text-ink-3 transition-colors duration-100 hover:bg-hover hover:text-ink"
                >
                  {state.locale === "zh" ? "清空" : "Clear"}
                </button>
              </>
            )}

            {!isNews && !state.isDockedPane && (
              <>
                <button
                  type="button"
                  onClick={() => postToNative("togglePinPanel")}
                  title={
                    state.isPinnedPanel
                      ? state.locale === "zh"
                        ? "已固定窗口（点击取消固定）"
                        : "Pinned (click to unpin)"
                      : state.locale === "zh"
                        ? "固定悬浮窗（切换窗口时不自动关闭）"
                        : "Pin panel open"
                  }
                  className={`flex size-7.5 items-center justify-center rounded-[7px] transition-colors duration-100 ${
                    state.isPinnedPanel
                      ? "bg-accent-tint text-accent-ink"
                      : "text-ink-3 hover:bg-hover hover:text-ink"
                  }`}
                >
                  <svg width="14" height="14" viewBox="0 0 24 24" fill={state.isPinnedPanel ? "currentColor" : "none"} stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round">
                    <path d="M12 17v5M5 9l7-7 7 7-3 3v4H8v-4z" />
                  </svg>
                </button>
                <button
                  type="button"
                  onClick={() => postToNative("dockToPane")}
                  title={state.locale === "zh" ? "在编辑器分屏中打开" : "Open in split pane"}
                  className="flex h-7.5 items-center gap-1.5 rounded-[7px] px-2.5 text-[13px] font-medium text-ink-2 transition-colors duration-100 hover:bg-hover hover:text-ink"
                >
                  <svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.9" strokeLinecap="round" strokeLinejoin="round">
                    <rect x="3" y="4" width="18" height="16" rx="2.5" />
                    <path d="M14 4v16" />
                  </svg>
                  <span>{state.locale === "zh" ? "分屏" : "Dock"}</span>
                </button>
              </>
            )}

            {isNews && (
              <button
                type="button"
                onClick={() => postToNative("openSettings", { target: "newsBot" })}
                title={state.locale === "zh" ? "设置" : "Settings"}
                className="flex size-8 items-center justify-center rounded-[7px] text-ink-3 transition-colors duration-100 hover:bg-hover hover:text-ink"
              >
                <svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.9" strokeLinecap="round" strokeLinejoin="round">
                  <circle cx="12" cy="12" r="3" />
                  <path d="M19.4 15a1.65 1.65 0 0 0 .33 1.82l.06.06a2 2 0 1 1-2.83 2.83l-.06-.06a1.65 1.65 0 0 0-1.82-.33 1.65 1.65 0 0 0-1 1.51V21a2 2 0 0 1-4 0v-.09A1.65 1.65 0 0 0 9 19.4a1.65 1.65 0 0 0-1.82.33l-.06.06a2 2 0 1 1-2.83-2.83l.06-.06a1.65 1.65 0 0 0 .33-1.82 1.65 1.65 0 0 0-1.51-1H3a2 2 0 0 1 0-4h.09A1.65 1.65 0 0 0 4.6 9a1.65 1.65 0 0 0-.33-1.82l-.06-.06a2 2 0 1 1 2.83-2.83l.06.06a1.65 1.65 0 0 0 1.82.33H9a1.65 1.65 0 0 0 1-1.51V3a2 2 0 0 1 4 0v.09a1.65 1.65 0 0 0 1 1.51 1.65 1.65 0 0 0 1.82-.33l.06-.06a2 2 0 1 1 2.83 2.83l-.06.06a1.65 1.65 0 0 0-.33 1.82V9c.26.604.852.997 1.51 1H21a2 2 0 0 1 0 4h-.09a1.65 1.65 0 0 0-1.51 1z" />
                </svg>
              </button>
            )}

            {!isNews && !state.isDockedPane && (
              <button
                type="button"
                onClick={() => postToNative("dismissPanel")}
                title={state.locale === "zh" ? "关闭悬浮窗" : "Close window"}
                aria-label={state.locale === "zh" ? "关闭悬浮窗" : "Close window"}
                className="flex size-8 items-center justify-center rounded-[7px] text-ink-3 transition-colors duration-100 hover:bg-hover hover:text-ink"
              >
                <svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.1" strokeLinecap="round">
                  <path d="M18 6L6 18M6 6l12 12" />
                </svg>
              </button>
            )}
          </div>
        </header>

        {/* Background Worker Watchdog Strip */}
        {!isNews && mainView === "chat" && state.backgroundWorkers && state.backgroundWorkers.length > 0 && (
          <div className="flex shrink-0 flex-wrap items-center gap-2 border-b border-line bg-surface/65 px-4 py-1.5">
            {state.backgroundWorkers.map((worker) => (
              <div
                key={worker.id}
                className="flex max-w-full items-center gap-2 rounded-full border border-line bg-page px-2.5 py-1 text-[12px] text-ink-2"
              >
                <span
                  className={`size-1.5 shrink-0 rounded-full ${
                    worker.status === "running"
                      ? "animate-pulse bg-accent"
                      : worker.status === "done"
                        ? "bg-green"
                        : "bg-red"
                  }`}
                />
                <span className="max-w-[240px] truncate font-medium text-ink">{worker.title}</span>
                {worker.detail && (
                  <span className="hidden max-w-[200px] truncate text-[11px] text-ink-3 sm:inline">
                    {worker.detail}
                  </span>
                )}
                {worker.status === "done" && worker.actionBoard && (
                  <button
                    type="button"
                    onClick={() =>
                      postToNative("openWorkerAction", {
                        board: worker.actionBoard,
                        query: worker.actionQuery || "",
                      })
                    }
                    className="shrink-0 rounded-full bg-accent-tint px-2 py-0.5 text-[11px] font-medium text-accent-ink transition-colors hover:opacity-85"
                  >
                    {state.locale === "zh" ? "去查看" : "Open"}
                  </button>
                )}
                <button
                  type="button"
                  onClick={() => postToNative("dismissWorker", { id: worker.id })}
                  className="shrink-0 text-ink-3 hover:text-ink"
                  aria-label="Dismiss worker"
                >
                  ×
                </button>
              </div>
            ))}
          </div>
        )}

        {/* Bot Board, Meeting Room OR Direct Chat Thread */}
        {!isNews && mainView === "home" ? (
          <ButlerHomeView
            needsYou={state.homeNeedsYou ?? EMPTY_NEEDS_YOU}
            inProgress={inProgressActivities}
            history={state.homeHistory ?? EMPTY_HISTORY}
            automations={state.homeAutomations ?? EMPTY_AUTOMATIONS}
            contacts={contacts}
            stats={state.homeStats}
            locale={state.locale}
          />
        ) : !isNews && mainView === "board" ? (
          <BotActivityBoard
            items={botActivities}
            timeline={state.boardTimeline ?? EMPTY_TIMELINE}
            filter={boardFilter}
            locale={state.locale}
            onChangeFilter={setBoardFilter}
            onOpenDirectChat={handleOpenDirectChat}
            onOpenDeliverable={handleOpenDeliverable}
          />
        ) : isMeetingRoom ? (
          <MeetingRoomView
            locale={state.locale}
            activeSessionID={state.activeMeetingSessionID}
            activeSessionTitle={activeMeetingGroup?.title}
            isOwner={(activeMeetingGroup?.ownerID ?? "user") === "user"}
            messages={state.meetingRoomMessages ?? EMPTY_MEETING_MESSAGES}
            participants={state.meetingRoomBots ?? EMPTY_MEETING_BOTS}
            isConvening={Boolean(state.meetingRoomIsConvening)}
            availableModels={state.availableModels}
            selectedModelID={state.selectedModelID}
            selectedModelTitle={state.selectedModelTitle}
            stickers={state.stickerCatalog ?? EMPTY_STICKERS}
            userAvatarURL={state.userAvatarURL}
            membersDrawerOpen={membersDrawerOpen}
            membersDrawerFocus={membersDrawerFocus}
            onCloseMembersDrawer={handleCloseMembersDrawer}
            onSend={handleMeetingSend}
            onAbort={handleMeetingAbort}
            onSelectModel={handleSelectModel}
            onOpenSettings={handleOpenBotSettings}
            onOpenBotConfig={handleOpenBotConfig}
            onToggleParticipant={handleToggleMeetingParticipant}
            onOpenCreateBot={handleOpenCreateBotSheet}
            onDissolveSession={handleDissolveActiveMeeting}
            onUploadSticker={handleUploadSticker}
            onRefreshStickers={handleRefreshStickers}
            onToggleFavoriteSticker={handleToggleFavoriteSticker}
            onSearchOnlineStickers={handleSearchOnlineStickers}
          />
        ) : !hasMessages ? (
          <div className="bui-scroll flex min-h-0 flex-1 flex-col justify-center overflow-y-auto px-5 py-6">
            <div className="mx-auto flex w-full max-w-[680px] flex-col">
              {!isNews && (
                <div className="mb-5" style={homeRevealStyle(revealStage >= 1)}>
                  <h1 className="text-[22px] font-semibold tracking-[-0.02em] text-ink">
                    {butlerEmptyHeading}
                  </h1>
                </div>
              )}

              <div style={homeRevealStyle(isNews ? true : revealStage >= 2)}>
                <PromptBar
                  ref={promptBarRef}
                  tall={!isNews}
                  placeholder={state.placeholder}
                  locale={state.locale}
                  isStreaming={state.isStreaming}
                  availableModels={state.availableModels}
                  selectedModelID={state.selectedModelID}
                  selectedModelTitle={state.selectedModelTitle}
                  contextSources={state.contextSources}
                  slashCommands={state.slashCommands}
                  availableDocuments={availableDocuments}
                  availableBots={availableBots}
                  stickers={state.stickerCatalog ?? EMPTY_STICKERS}
                  quotedExcerpt={effectiveQuote}
                  effort={state.effort}
                  showEffort={false}
                  onClearQuote={handleClearQuote}
                  onSelectModel={handleSelectModel}
                  onSelectEffort={handleSelectEffort}
                  onOpenSettings={handleOpenGatewaySettings}
                  onUploadSticker={handleUploadSticker}
                  onRefreshStickers={handleRefreshStickers}
                  onToggleFavoriteSticker={handleToggleFavoriteSticker}
                  onSearchOnlineStickers={handleSearchOnlineStickers}
                  onSend={handleSend}
                  onAbort={handleAbort}
                />
              </div>
            </div>
          </div>
        ) : (
          <div className="relative flex min-h-0 flex-1 flex-col">
            <div ref={scrollRef} className="bui-scroll min-h-0 flex-1 overflow-y-auto overscroll-contain">
              <div
                className="mx-auto flex w-full max-w-[680px] flex-col gap-5 px-5 pt-5"
                style={{ paddingBottom: composerH + 24 }}
              >
                <ChatMessageList
                  messages={state.messages}
                  locale={state.locale}
                  isNews={isNews}
                  isStreaming={state.isStreaming}
                  streamingStatusLabel={state.streamingStatusLabel}
                  errorMessage={state.errorMessage}
                  userAvatarURL={state.userAvatarURL}
                  botAvatarURL={activeContact?.avatarURL || state.botAvatarDataURL}
                  botName={activeContact?.name || state.botName}
                  onRetry={handleRetry}
                  onInsert={handleInsertToEditor}
                  onOpenNote={handleOpenNewDocument}
                  onOpenGatewaySettings={handleOpenGatewaySettings}
                  onOpenBotConfig={handleOpenBotConfig}
                  onOpenDeliverable={handleOpenDeliverable}
                  onPreviewSticker={handlePreviewSticker}
                />
              </div>
            </div>

            {showScrollPill && (
              <button
                type="button"
                className="bf-scroll-pill"
                style={{ bottom: composerH + 14 }}
                onClick={() => {
                  const el = scrollRef.current;
                  if (el) el.scrollTo({ top: el.scrollHeight, behavior: "smooth" });
                }}
              >
                <span>{state.locale === "zh" ? "回到底部" : "Jump to latest"}</span>
                <span aria-hidden="true">↓</span>
              </button>
            )}

            {/* Soft gradient fade into floating PromptBar */}
            <div
              className="pointer-events-none absolute inset-x-0 bottom-0"
              style={{
                height: composerH + 26,
                background: "linear-gradient(to top, var(--page) 68%, transparent)",
              }}
            />

            {/* Floating PromptBar */}
            <div ref={composerRef} className="absolute inset-x-0 bottom-0 px-4 pb-3.5">
              <div className="mx-auto max-w-[680px]">
                <PromptBar
                  ref={promptBarRef}
                  placeholder={state.placeholder}
                  locale={state.locale}
                  isStreaming={state.isStreaming}
                  availableModels={state.availableModels}
                  selectedModelID={state.selectedModelID}
                  selectedModelTitle={state.selectedModelTitle}
                  contextSources={state.contextSources}
                  slashCommands={state.slashCommands}
                  availableDocuments={availableDocuments}
                  availableBots={availableBots}
                  stickers={state.stickerCatalog ?? EMPTY_STICKERS}
                  quotedExcerpt={effectiveQuote}
                  effort={state.effort}
                  showEffort={false}
                  onClearQuote={handleClearQuote}
                  onSelectModel={handleSelectModel}
                  onSelectEffort={handleSelectEffort}
                  onOpenSettings={handleOpenGatewaySettings}
                  onUploadSticker={handleUploadSticker}
                  onRefreshStickers={handleRefreshStickers}
                  onToggleFavoriteSticker={handleToggleFavoriteSticker}
                  onSearchOnlineStickers={handleSearchOnlineStickers}
                  onSend={handleSend}
                  onAbort={handleAbort}
                />
              </div>
            </div>
          </div>
        )}
      </section>

      <CreateGroupModal
        open={createGroupOpen}
        locale={state.locale}
        contacts={contacts}
        onClose={() => setCreateGroupOpen(false)}
        onCreate={(title, participantIDs) =>
          postToNative("createGroupSession", { title, participantIDs })
        }
      />

      {lightboxSticker && (
        <div
          onClick={() => setLightboxSticker(null)}
          className="fixed inset-0 z-50 flex items-center justify-center bg-black/55 p-6"
        >
          <div className="flex max-w-[360px] flex-col items-center gap-2 rounded-[14px] bg-surface p-3 shadow-overlay">
            <img
              src={lightboxSticker.url}
              alt={lightboxSticker.caption || "Sticker"}
              className="max-h-[300px] max-w-[320px] rounded-[10px] object-contain"
            />
            {lightboxSticker.caption && (
              <span className="text-[12.5px] text-ink-2">{lightboxSticker.caption}</span>
            )}
          </div>
        </div>
      )}
    </main>
  );
}
