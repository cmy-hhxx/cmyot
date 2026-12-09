export type AgentMode = "butler" | "news";

export type EffortLevel = "simple" | "balanced" | "deep";

export type ThinkingStep = {
  id: string;
  label: string;
  chip?: string;
  status: "running" | "done" | "error";
  mono?: boolean;
  detail?: string[];
  durationMs?: number;
  kind?: "thinking" | "tool";
  startedAtMs?: number;
};

export type ToolReceipt = {
  id: string;
  label: string;
  detail?: string;
  status?: "done" | "error";
};

export type AutonomousDeliverable = {
  id: string;
  kind: "document" | "board" | "memory" | string;
  targetID: string;
  title: string;
  subtitle?: string;
};

export type AutonomousWorkReport = {
  missionID: string;
  botID: string;
  botName: string;
  title: string;
  summary: string;
  steps: string[];
  deliverables: AutonomousDeliverable[];
  completedAtMs: number;
};

export type BriefingQuote = {
  name: string;
  symbol: string;
  price: string;
  change: string;
  isUp: boolean;
};

export type BriefingCheckItem = {
  text: string;
  isDone: boolean;
};

export type BriefingProgress = {
  done: number;
  total: number;
};

export type BriefingAction = {
  id: string;
  title: string;
  kind: string;
  payload?: string | null;
  assignee?: string | null;
};

export type ButlerBriefing = {
  category: string;
  headline: string;
  body: string;
  urgency?: string | null;
  sourceTitle?: string | null;
  sourceDocumentID?: string | null;
  quotes?: BriefingQuote[];
  checklist?: BriefingCheckItem[];
  progress?: BriefingProgress | null;
  actions?: BriefingAction[];
  createdAtMs?: number;
  dedupKey?: string | null;
  resolution?: string | null;
  suggestion?: string | null;
  botID?: string | null;
  botName?: string | null;
  botAvatarURL?: string | null;
};

export type NeedsYouPayload = {
  requestID: string;
  question: string;
  options?: string[];
  method?: string;
  placeholder?: string | null;
  message?: string | null;
  createdAtMs?: number;
  status?: "pending" | "answered" | "cancelled" | "expired" | string | null;
  answer?: string | null;
  askerBotID?: string | null;
  askerName?: string | null;
  askerSlot?: number | null;
};

export type AgentMessage = {
  id: string;
  role: "user" | "assistant";
  text: string;
  thinking?: string;
  thinkingDurationMs?: number;
  steps?: ThinkingStep[];
  toolChips?: ToolReceipt[];
  followUps?: string[];
  isStreaming?: boolean;
  isError?: boolean;
  quoteContext?: string;
  createdAt?: number;
  attachedDocuments?: string[];
  delegatedBotID?: string;
  delegatedBotName?: string;
  delegatedModel?: string;
  stickerID?: string | null;
  stickerURL?: string | null;
  stickerCaption?: string | null;
  workReport?: AutonomousWorkReport | null;
  briefing?: ButlerBriefing | null;
  needsYou?: NeedsYouPayload | null;
};

export type SessionSummary = {
  id: string;
  title: string;
  isPinned: boolean;
  messageCount?: number;
  updatedAt?: number;
  workspaceID?: string | null;
  workspacePath?: string | null;
  workspaceName?: string | null;
  sortOrder?: number;
  botID?: string;
  unreadCount?: number;
  lastMessagePreview?: string;
};

export type ContactSummary = {
  id: string;
  name: string;
  nickname: string;
  handle: string;
  tagline: string;
  accentHex: string;
  avatarURL?: string | null;
  isCustom: boolean;
  isButler: boolean;
  sessionID?: string | null;
  unreadCount: number;
  lastMessagePreview?: string | null;
  updatedAt?: number | null;
  isPinned: boolean;
};

export type HomeHistoryItem = {
  id: string;
  category: string;
  headline: string;
  createdAtMs: number;
};

export type HomeStats = {
  needsYou: number;
  inProgress: number;
  todayReports: number;
  weekCompleted: number;
};

export type HomeAutomationItem = {
  id: string;
  botID: string;
  botName: string;
  title: string;
  when: string;
  isPaused: boolean;
  runCount: number;
  lastRunAtMs?: number | null;
};

export type SidebarTab = "messages" | "contacts" | "board" | "home";

export type BoardFilter = "all" | "working" | "active" | "standby";

export type BotActivityItem = {
  id: string;
  botID: string;
  botName: string;
  botAvatarURL?: string | null;
  botAccentHex: string;
  moodLabel: string;
  roleLabel: string;
  recentAction: string;
  recentDetail: string;
  updatedAtMs?: number | null;
  sessionCount: number;
  reportedToButler: boolean;
  status?: "working" | "active" | "standby";
  currentTaskTitle?: string | null;
  currentTaskSummary?: string | null;
  todayTaskCount?: number;
  deliverableKind?: string | null;
  deliverableTargetID?: string | null;
  deliverableTitle?: string | null;
  lastChatPreview?: string | null;
};

export type BoardTimelineEvent = {
  id: string;
  botID: string;
  botName: string;
  botAvatarURL?: string | null;
  botAccentHex: string;
  status: "running" | "done" | "error";
  title: string;
  detail?: string | null;
  deliverableKind?: string | null;
  deliverableTargetID?: string | null;
  deliverableTitle?: string | null;
  timestampMs: number;
};

export type WorkspaceOption = {
  id: string;
  path: string;
  name: string;
  folderPath?: string | null;
  subtitle: string;
  isFolderBacked: boolean;
  isOpenInEditor: boolean;
};

export type DocumentMentionItem = {
  id: string;
  title: string;
  desc: string;
  sourceKind: "open_tab" | "stored_doc" | "weekly_report" | "workspace_file";
  filePath?: string | null;
  isActive?: boolean;
};

export type BotMentionItem = {
  id: string;
  name: string;
  nickname: string;
  handle: string;
  tagline: string;
  accentHex: string;
  model?: string | null;
  avatarURL?: string | null;
  isCustom?: boolean;
};

export type AttachedDocumentRef = {
  id: string;
  title: string;
  sourceKind: DocumentMentionItem["sourceKind"];
  filePath?: string | null;
};

export type ModelOption = {
  id: string;
  modelID: string;
  title: string;
  endpointID?: string;
  tag?: string;
  isFlagship?: boolean;
};

export type QuickSuggestion = {
  id: string;
  label: string;
  prompt: string;
  icon?: "stock" | "news" | "doc" | "search" | "spark" | "note" | "code" | "memory";
};

export type ContextSourceItem = {
  key: string;
  name: string;
  desc: string;
  glyph: "doc" | "selection" | "market" | "news" | "memory" | "globe";
  insertText: string;
};

export type SlashCommandItem = {
  key: string;
  name: string;
  desc: string;
  insertText: string;
};

export type ButlerProactiveCard = {
  id: string;
  badge: string;
  title: string;
  subtitle: string;
  prompt: string;
  icon: "market" | "podcast" | "news" | "memory" | "sparkle";
};

export type ButlerBackgroundWorker = {
  id: string;
  title: string;
  status: "running" | "done" | "error";
  detail?: string;
  actionBoard?: string;
  actionQuery?: string;
  updatedAtMs: number;
};

export type MeetingRoomMessage = {
  id: string;
  role: "user" | "bot";
  botID?: string | null;
  botName?: string | null;
  botHandle?: string | null;
  botAccentHex?: string | null;
  botRoleLabel?: string | null;
  botMoodLabel?: string | null;
  botAvatarURL?: string | null;
  text: string;
  stickerID?: string | null;
  stickerURL?: string | null;
  stickerCaption?: string | null;
  status: "speaking" | "done" | "error";
  receipts: string[];
  delegatedFromButler: boolean;
  createdAtMs: number;
};

export type MeetingRoomParticipant = {
  id: string;
  name: string;
  nickname: string;
  handle: string;
  roleLabel: string;
  accentHex: string;
  status: "idle" | "thinking" | "speaking" | "done" | "updated";
  todayBadge: string;
  moodLabel?: string | null;
  avatarURL?: string | null;
  isSelected?: boolean;
  isCustom?: boolean;
};

export type MeetingRoomSessionSummary = {
  id: string;
  title: string;
  isPinned: boolean;
  updatedAt: number;
  participantIDs: string[];
  ownerID?: string;
  lastMessagePreview?: string | null;
};

export type StickerItem = {
  id: string;
  url: string;
  category: string;
  ocrText: string;
  meaning: string;
  moods: string[];
  tags: string[];
  isFavorite: boolean;
  isAnimated: boolean;
  useCount: number;
};

export type HostState = {
  mode: AgentMode;
  isDark: boolean;
  locale: "zh" | "en";
  botName: string;
  botNickname: string;
  botAvatarDataURL?: string | null;
  piAvailable: boolean;
  piStatusLabel?: string;
  isPinnedPanel?: boolean;
  isDockedPane?: boolean;
  showSidebar?: boolean;
  sessions: SessionSummary[];
  activeSessionID: string;
  messages: AgentMessage[];
  isStreaming: boolean;
  streamingStatusLabel?: string;
  errorMessage?: string | null;
  placeholder: string;
  greetingName?: string;
  greetingSubtitle?: string | null;
  articleTitle?: string;
  articleSource?: string;
  quotedExcerpt?: string | null;
  availableModels: ModelOption[];
  selectedModelID: string;
  selectedModelTitle: string;
  effort?: EffortLevel;
  suggestions: QuickSuggestion[];
  contextSources: ContextSourceItem[];
  slashCommands: SlashCommandItem[];
  availableWorkspaces?: WorkspaceOption[];
  availableDocuments?: DocumentMentionItem[];
  availableBots?: BotMentionItem[];
  themePageHex?: string | null;
  themeCanvasHex?: string | null;
  proactiveCards?: ButlerProactiveCard[];
  backgroundWorkers?: ButlerBackgroundWorker[];
  meetingRoomActive?: boolean;
  meetingRoomIsConvening?: boolean;
  meetingRoomMessages?: MeetingRoomMessage[];
  meetingRoomBots?: MeetingRoomParticipant[];
  meetingRoomSessions?: MeetingRoomSessionSummary[];
  activeMeetingSessionID?: string;
  stickerCatalog?: StickerItem[];
  userAvatarURL?: string | null;
  onlineStickerExpansionEnabled?: boolean;
  contacts?: ContactSummary[];
  activeBotID?: string;
  totalUnread?: number;
  botActivities?: BotActivityItem[];
  homeNeedsYou?: NeedsYouPayload[];
  homeHistory?: HomeHistoryItem[];
  homeAutomations?: HomeAutomationItem[];
  homeStats?: HomeStats;
  boardTimeline?: BoardTimelineEvent[];
};

export type StreamPatch = {
  messageId: string;
  text?: string;
  thinking?: string;
  thinkingDurationMs?: number;
  steps?: ThinkingStep[];
  statusLabel?: string;
};
