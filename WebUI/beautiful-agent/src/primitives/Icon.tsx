import { memo, type CSSProperties, type ReactNode } from "react";

/* ─────────────────────────────────────────────────────────
 * UNIFIED ICON PRIMITIVE (Lucide-spec 24×24 optical grid)
 *   · Single source of truth for every glyph in WebUI
 *   · Uniform 1.75px optical stroke, round caps & joins
 *   · Pixel-grid aligned within a 2px safe zone (2..22)
 *   · Zero scattered inline <svg> markup across components
 * ───────────────────────────────────────────────────────── */

export type IconName =
  | "alignLeft"
  | "arrowDown"
  | "arrowUp"
  | "barChart"
  | "bookmark"
  | "check"
  | "chevronDown"
  | "chevronRight"
  | "code"
  | "copy"
  | "cornerDownLeft"
  | "file"
  | "filePlus"
  | "fileText"
  | "globe"
  | "layoutGrid"
  | "messageCircle"
  | "moreHorizontal"
  | "newspaper"
  | "panelLeft"
  | "panelRight"
  | "pencil"
  | "pin"
  | "plus"
  | "rotateCw"
  | "search"
  | "settings"
  | "smile"
  | "trash"
  | "user"
  | "users"
  | "x";

type IconProps = {
  name: IconName;
  size?: number;
  filled?: boolean;
  className?: string;
  style?: CSSProperties;
};

const OPTICAL_STROKE_WIDTH = 1.75;

function renderGlyph(name: IconName, filled: boolean): ReactNode {
  switch (name) {
    case "alignLeft":
      return <path d="M4 7h16M4 12h10M4 17h13" />;
    case "arrowDown":
      return <path d="M12 5v14M6 13l6 6 6-6" />;
    case "arrowUp":
      return <path d="M12 19V5M6 11l6-6 6 6" />;
    case "barChart":
      return (
        <>
          <rect x="3" y="4" width="18" height="16" rx="2" />
          <path d="M8 15v-3M12 15V9M16 15v-5" />
        </>
      );
    case "bookmark":
      return <path d="M19 21l-7-4.5L5 21V5a2 2 0 0 1 2-2h10a2 2 0 0 1 2 2z" />;
    case "check":
      return <path d="M20 6L9 17l-5-5" />;
    case "chevronDown":
      return <path d="M6 9l6 6 6-6" />;
    case "chevronRight":
      return <path d="M9 6l6 6-6 6" />;
    case "code":
      return <path d="M16 18l6-6-6-6M8 6l-6 6 6 6" />;
    case "copy":
      return (
        <>
          <rect x="9" y="9" width="11" height="11" rx="2" />
          <path d="M5 15H4a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2h9a2 2 0 0 1 2 2v1" />
        </>
      );
    case "cornerDownLeft":
      return <path d="M9 10l-5 5 5 5M20 4v7a4 4 0 0 1-4 4H4" />;
    case "file":
      return (
        <>
          <path d="M14 3H6a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V9z" />
          <path d="M14 3v6h6" />
        </>
      );
    case "filePlus":
      return (
        <>
          <path d="M14 3H6a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V9z" />
          <path d="M14 3v6h6M12 17v-5M9.5 14.5h5" />
        </>
      );
    case "fileText":
      return (
        <>
          <path d="M14 3H6a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V9z" />
          <path d="M14 3v6h6M8 13h8M8 17h5" />
        </>
      );
    case "globe":
      return (
        <>
          <circle cx="12" cy="12" r="9" />
          <path d="M3 12h18M12 3a13.5 13.5 0 0 1 3.6 9 13.5 13.5 0 0 1-3.6 9 13.5 13.5 0 0 1-3.6-9A13.5 13.5 0 0 1 12 3z" />
        </>
      );
    case "layoutGrid":
      return (
        <>
          <rect x="3" y="3" width="7" height="7" rx="1.5" />
          <rect x="14" y="3" width="7" height="7" rx="1.5" />
          <rect x="3" y="14" width="7" height="7" rx="1.5" />
          <rect x="14" y="14" width="7" height="7" rx="1.5" />
        </>
      );
    case "messageCircle":
      return <path d="M21 12a8.5 8.5 0 0 1-12.3 7.6L4 21l1.4-4.5A8.5 8.5 0 1 1 21 12z" />;
    case "moreHorizontal":
      return (
        <g fill="currentColor" stroke="none">
          <circle cx="6" cy="12" r="1.5" />
          <circle cx="12" cy="12" r="1.5" />
          <circle cx="18" cy="12" r="1.5" />
        </g>
      );
    case "newspaper":
      return (
        <>
          <rect x="4" y="5" width="16" height="14" rx="2" />
          <path d="M8 9h8M8 13h5" />
        </>
      );
    case "panelLeft":
      return (
        <>
          <rect x="3" y="4" width="18" height="16" rx="2" />
          <path d="M9 4v16" />
        </>
      );
    case "panelRight":
      return (
        <>
          <rect x="3" y="4" width="18" height="16" rx="2" />
          <path d="M15 4v16" />
        </>
      );
    case "pencil":
      return <path d="M12 20h8M16.5 3.5a2.1 2.1 0 0 1 3 3L8 18l-4 1 1-4z" />;
    case "pin":
      return (
        <>
          <path d="M12 17v4" />
          <path
            d="M9 4h6l-1 6 3 3v2H7v-2l3-3-1-6z"
            fill={filled ? "currentColor" : "none"}
          />
        </>
      );
    case "plus":
      return <path d="M12 5v14M5 12h14" />;
    case "rotateCw":
      return <path d="M21 12a9 9 0 1 1-2.6-6.4M21 3v6h-6" />;
    case "search":
      return (
        <>
          <circle cx="11" cy="11" r="7" />
          <path d="M20 20l-4-4" />
        </>
      );
    case "settings":
      return (
        <>
          <path d="M4 6h16M4 12h16M4 18h16" />
          <circle cx="9" cy="6" r="2" fill="var(--surface, #fff)" />
          <circle cx="15" cy="12" r="2" fill="var(--surface, #fff)" />
          <circle cx="10" cy="18" r="2" fill="var(--surface, #fff)" />
        </>
      );
    case "smile":
      return (
        <>
          <circle cx="12" cy="12" r="9" />
          <path d="M9 10h.01M15 10h.01M8.5 14.5a4 4 0 0 0 7 0" />
        </>
      );
    case "trash":
      return <path d="M4 6h16M9 6V4h6v2M18 6l-1 14H7L6 6" />;
    case "user":
      return (
        <>
          <circle cx="12" cy="8.5" r="3" />
          <path d="M6 19.5a6 6 0 0 1 12 0" />
        </>
      );
    case "users":
      return (
        <>
          <circle cx="9" cy="8.5" r="3" />
          <path d="M3.5 19.5a5.5 5.5 0 0 1 11 0" />
          <circle cx="17" cy="9.5" r="2.2" />
          <path d="M16.5 19.5a4 4 0 0 1 4-4" />
        </>
      );
    case "x":
      return <path d="M18 6L6 18M6 6l12 12" />;
  }
}

const Icon = memo(function Icon({
  name,
  size = 14,
  filled = false,
  className,
  style,
}: IconProps) {
  return (
    <svg
      width={size}
      height={size}
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      strokeWidth={OPTICAL_STROKE_WIDTH}
      strokeLinecap="round"
      strokeLinejoin="round"
      aria-hidden="true"
      className={className ? `shrink-0 ${className}` : "shrink-0"}
      style={style}
    >
      {renderGlyph(name, filled)}
    </svg>
  );
});

export default Icon;
