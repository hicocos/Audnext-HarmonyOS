// The site returns progressively richer representations. A card is never proof of play permission.
export interface Page<T> {
  items: T[];
  next_cursor?: string;
  current_page?: number;
  total_pages?: number;
}

export interface CaptchaScene {
  captcha_id: string;
  mode: string;
  after?: number;
}

export interface CaptchaConfig {
  language?: string;
  timeout_ms?: number;
  hide_success?: boolean;
  outside_close?: boolean;
  scenes: Record<string, CaptchaScene>;
}

export interface Site {
  name: string;
  setup_required?: boolean;
  maintenance?: boolean;
  web_playback?: boolean;
  web_download?: boolean;
  announcement?: string;
  contact?: string;
  help?: string;
  registration?: string;
  registration_email_required?: boolean;
  telegram_bot?: string;
  geetest?: CaptchaConfig;
  recent_item_sort?: boolean;
  presence_state?: boolean;
  track_favorites?: boolean;
  collection_tracks?: boolean;
  site_messages?: boolean;
}

export interface Device {
  device_id: string;
  name?: string;
  created_at?: string;
  revoked_at?: string;
}

export interface Limits {
  device_limit: number;
  playback_limit: number;
  download_limit: number;
  sync_batch: number;
}

export interface Account {
  username: string;
  user_id?: string;
  avatar_id?: string;
  administrator?: boolean;
  limits: Limits;
}

export interface Identity {
  origin: string;
  userId: string;
  deviceId: string;
}

export function ownerKey(id: Identity): string {
  return [id.origin, id.userId, id.deviceId].join('|');
}

export interface Profile extends Identity {
  localCA?: string;
  site: Site;
  account: Account;
  updated: number;
}

export interface Library {
  library_id: string;
  name: string;
  availability?: string;
}

export interface Point {
  book_ms: number;
  media_version_id: string;
  track_id: string;
  track_ms: number;
}

export interface Track {
  track_id: string;
  offset_ms: number;
  duration_ms: number;
  ordinal?: number;
  label?: string;
}

export interface Chapter {
  chapter_id: string;
  title: string;
  start_ms: number;
  end_ms: number;
}

export interface Timeline {
  media_version_id: string;
  duration_ms: number;
  tracks: Track[];
  chapters?: Chapter[];
}

export interface Progress {
  revision: number;
  position?: Point;
  item_id?: string;
}

export interface Cover {
  url: string;
}

export interface Person {
  id: string;
  name: string;
  volume?: number;
  sequence?: string;
}

export interface EntityAvatar {
  avatar_id: string;
  url?: string;
}

export interface Entity {
  entity_id: string;
  name: string;
  item_count: number;
  avatar?: EntityAvatar;
}

export interface Card {
  series_volume?: number;
  authors?: string[];
  narrators?: string[];
  favorite?: boolean;
  has_audio?: boolean;
  completed?: boolean;
  completion_revision?: number;
  progress_ms?: number;
}

export interface Permissions {
  play: boolean;
  download: boolean;
}

export interface Book {
  item_id: string;
  title: string;
  recent_revision?: number;
  library_id?: string;
  media_version_id?: string;
  duration_ms?: number;
  availability?: string;
  status_reason?: string;
  cover?: Cover;
  card?: Card;
  permissions?: Permissions;
  timeline?: Timeline;
  favorite?: boolean;
  authors?: Person[];
  narrators?: Person[];
  series?: Person[];
  description?: string;
  tags?: string[];
}

export interface Preview {
  duration_ms?: number;
  cover_url?: string;
  has_audio?: boolean;
  playable?: boolean;
}

export interface Entry {
  item_id: string;
  title: string;
  preview?: Preview;
  position?: Point;
  revision?: number;
  track?: Track;
  track_current?: boolean;
  source_track_id?: string;
  media_version_id?: string;
}

export function entryBook(value: Entry): Book {
  return {
    item_id: value.item_id, title: value.title, recent_revision: value.revision,
    cover: value.preview?.cover_url ? { url: value.preview.cover_url } : undefined,
    media_version_id: value.position?.media_version_id ?? value.media_version_id,
    duration_ms: value.preview?.duration_ms,
    card: { has_audio: value.preview?.has_audio, progress_ms: value.position?.book_ms }
  };
}

export interface ShelfEntry {
  item: Book;
  added_at: string;
}

export interface LibraryCounts {
  readable_items: number;
  in_progress_items: number;
  completed_items: number;
}

export interface Home {
  counts: LibraryCounts;
  recently_added: Book[];
  continue_series: Book[];
}

export interface Bookmark {
  bookmark_id: string;
  revision: number;
  position: Point;
  note: string;
  pending?: boolean;
  issue?: string;
}

export interface Collection {
  local?: boolean;
  collection_id: string;
  revision: number;
  name?: string;
  items?: Entry[];
  item_count?: number;
  track_count?: number;
}

export interface TrackFavorite {
  item: Book;
  track: Track;
  media_version_id: string;
  playable: boolean;
}

export interface Session {
  session_id: string;
  branch_id: string;
  device_id: string;
  item_id: string;
  media_version_id: string;
  state: string;
  branch_mode: string;
  initial_base_revision: number;
  start_position: Point;
  active_until: string;
  sync_deadline_at: string;
  track_selection?: boolean;
}

export interface MediaResource {
  kind: string;
  url: string;
  track_id?: string;
  resource_id?: string;
  time_origin_ms: number;
  window_end_ms?: number;
  content_type: string;
  length_bytes?: number;
  etag?: string;
}

export interface Playback {
  state: string;
  mode: string;
  target_id: string;
  session: Session;
  timeline: Timeline;
  position: Point;
  resources?: MediaResource[];
  retry_after_seconds?: number;
}

export function people(book: Book, narrators: boolean = false): string {
  const card = narrators ? book.card?.narrators : book.card?.authors;
  const list = narrators ? book.narrators : book.authors;
  return (card ?? list?.map((person: Person) => person.name) ?? []).join('、');
}

export function statusText(book: Book): string {
  if (book.status_reason === 'root_offline') return '书库暂时离线';
  if (book.status_reason === 'missing') return '源文件缺失';
  if (book.status_reason === 'hidden') return '书籍已隐藏';
  if (book.availability === 'processing') return '音频处理中';
  if ((book.availability && book.availability !== 'available') || book.card?.has_audio === false) return '音频暂不可用';
  if (book.permissions?.play === false) return '当前账号没有这本书的播放权限';
  return '';
}

export function ensurePlayable(book: Book, site: Site): Timeline {
  if (site.web_playback === false) throw new Error('站点未开放同源播放，请联系管理员');
  const problem = statusText(book);
  if (problem) throw new Error(problem);
  if (book.availability !== 'available' || book.permissions?.play !== true) {
    throw new Error('站点未确认这本书的播放权限');
  }
  if (!book.media_version_id || !book.timeline || book.timeline.media_version_id !== book.media_version_id) {
    throw new Error('音频版本不可用，请刷新专辑');
  }
  return book.timeline;
}
