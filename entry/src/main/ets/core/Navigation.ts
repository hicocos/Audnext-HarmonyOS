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
