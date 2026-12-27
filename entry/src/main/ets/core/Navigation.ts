// Match the Android reader's content swipe: one tab per gesture and no
// wraparound. Keep the threshold reachable in the narrow half of split view.
export function tabAfterDrag(index: number, count: number, width: number, dx: number, dy: number): number {
  if (count < 2 || index < 0 || index >= count || !Number.isFinite(width) || width <= 0 ||
    !Number.isFinite(dx) || !Number.isFinite(dy) || Math.abs(dx) <= Math.abs(dy) ||
    Math.abs(dx) < Math.min(width * 0.22, 88)) return index;
  return Math.max(0, Math.min(count - 1, index + (dx < 0 ? 1 : -1)));
}

export function tabPull(width: number, dx: number): number {
  const limit = Math.min(54, width * 0.14);
  if (!Number.isFinite(dx) || !Number.isFinite(limit) || limit <= 0) return 0;
  return Math.max(-limit, Math.min(dx * 0.32, limit));
}

export type PageName =
  'find' | 'entity' | 'detail' | 'settings' | 'about' | 'marks' | 'sync' | 'history' | 'activity' |
  'journal' | 'calendar' | 'stats' | 'accounts' | 'avatar' | 'connection' | 'devices' | 'security' |
  'email' | 'export' | 'points' | 'messages' | 'feedback' | 'captions' | 'downloads' | 'collection' | 'audioFavorites';

export type PanelName = '' | 'addItems' | 'appearance' | 'albumMenu' | 'art' | 'avatarVerify' | 'book' | 'bookmarks' |
  'changelog' | 'chapters' | 'checkin' | 'clearExpired' | 'clearCovers' | 'clearSubtitles' | 'compareMark' | 'conflict' |
  'createExport' | 'createList' | 'download' | 'downloadSort' | 'editList' | 'events' | 'filters' | 'goal' |
  'help' | 'hideEvent' | 'hideFeedback' | 'homeActions' | 'library' | 'licenses' | 'listPicker' | 'logout' |
  'mark' | 'markFilter' | 'exportNotes' | 'more' | 'nextExport' | 'notice' | 'otherDevices' | 'password' | 'privacy' |
  'reminder' | 'removeAvatar' | 'removeCopy' | 'removeEmail' | 'removeNotice' | 'removeProfile' |
  'removeText' | 'renew' | 'repeat' | 'revoke' | 'sentence' | 'share' | 'siteCode' | 'siteHelp' | 'skip' |
  'sound' | 'source' | 'speed' | 'syncStyle' | 'systemSource' | 'systemSpeed' | 'textOptions' | 'timer' | 'tuneText' |
  'sharedSite' | 'batchDownload' | 'manageListening' | 'clearListening' | 'reviewCopies' | 'organizeCopies' | 'confirmMix' |
  'newRelease' | 'localHttp';

// A hinge is useful only when the application actually spans it. The display
// API reports physical pixels, whereas layout and the window may be in vp and
// offset from the origin (floating window, multi-window or an external screen).
export interface FoldLine {
  vertical: boolean;
  start: number;
  gap: number;
}

interface PixelRect {
  left: number;
  top: number;
  width: number;
  height: number;
}

interface ScreenSize {
  width: number;
  height: number;
  densityPixels: number;
  rotation: number;
}

export function windowFold(screen: ScreenSize, view: PixelRect, crease: PixelRect): FoldLine | undefined {
  const density = screen.densityPixels;
  if (![density, screen.width, screen.height, view.width, view.height].every(v => Number.isFinite(v) && v > 0) ||
    ![view.left, view.top, crease.left, crease.top, crease.width, crease.height].every(v => Number.isFinite(v)) ||
    crease.width < 0 || crease.height < 0 || crease.width === crease.height) return undefined;
  const tall = crease.height > crease.width;
  const span = tall ? crease.height : crease.width;
  const gap = tall ? crease.width : crease.height;
  // Some devices expose the crease in natural orientation even when rotated.
  // Convert only if its long edge agrees with the other display dimension.
  const turned = (screen.rotation === 1 || screen.rotation === 3) &&
    Math.abs(span - (tall ? screen.width : screen.height)) < Math.abs(span - (tall ? screen.height : screen.width));
  const vertical = turned ? !tall : tall;
  let start = tall ? crease.left : crease.top;
  if (turned && (tall ? screen.rotation === 3 : screen.rotation === 1)) {
    start = (vertical ? screen.width : screen.height) - start - gap;
  }
  start -= vertical ? view.left : view.top;
  const along = vertical ? view.height : view.width;
  const across = vertical ? view.width : view.height;
  if (span < along * 0.85 || gap > across * 0.15 || start <= 0 || start + gap >= across) return undefined;
  return { vertical, start: Math.floor(start / density), gap: Math.ceil(gap / density) };
}
