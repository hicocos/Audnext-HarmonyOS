import { i18n } from '@kit.LocalizationKit';
import { Discovery } from '../core/Discovery';
import { HomeCache } from '../core/HomeCache';
import { dailyWindow, dateKey } from '../core/History';
import { Listening } from '../core/Library';
import { SubtitleStore } from '../core/TimedText';
import { Book, Bookmark, Collection, Entry, Home, Library, Page, Profile, entryBook } from '../core/Models';
import { collectionBody, collectionPath, favorites, Inbox, isFavorite, libraries, params,
  allPages, catalog, missingEntries } from '../core/Library';
import { ApiError, Client, NetworkError, explain, safeId } from '../core/Site';
import { Store } from '../core/Store';
import { Branch, Completion, Journal, Resume } from '../core/Sync';
import { Notes } from '../core/Notes';
import { continueBooks, offlineTitles, Orders, unavailable } from '../core/Orders';
import { Downloads } from '../core/Downloads';
import { NativeServices } from '../platform/Database';
import { randomId } from '../platform/Network';

export function timeZone(): string {
  try {
    return i18n.getTimeZone().getID() || 'UTC';
  } catch {
    return 'UTC';
  }
}

@ObservedV2
export class Books {
  @Trace home?: Home;
  @Trace preview?: Home;
  private cachedHome: HomeCache;
  private loadedAt = 0;
  private started = false;
  private closed = false;
  warm?: (path: string, large: boolean, prefetch: boolean) => void;
  leadChanged?: (book: Book) => void;
  @Trace recent: Book[] = [];
  @Trace recentReady: boolean = false;
  @Trace usingCopies: boolean = false;
  @Trace denied: boolean = false;
  @Trace favoriteBooks: Book[] = [];
  @Trace completions: Map<string, Completion> = new Map();
  @Trace collections: Collection[] = [];
  @Trace localLists: boolean = false;
  downloads?: Downloads;
  online: () => boolean = () => true;
  @Trace history: Resume[] = [];
  @Trace unconfirmed: Map<string, Resume> = new Map();
  @Trace dailyGoal: number = 0;
  @Trace todayMs: number = 0;
  @Trace todayLocal: boolean = true;
  private summaryDay = '';
  @Trace conflicts: number = 0;
  @Trace subtitleLines: number = 0;
  @Trace unheard: boolean = true;
  @Trace picks: Book[] = [];
  @Trace roaming: Book[] = [];
  @Trace featured?: Book;
  @Trace nextPicks: boolean = false;
  @Trace paging: boolean = false;
  @Trace moreError: string = '';
  private selection?: Discovery;
  @Trace libraries: Library[] = [];
  @Trace library: string = '';
  @Trace busy: boolean = false;
  @Trace error: string = '';
  @Trace discoverError: string = '';
  @Trace shelfError: string = '';
  @Trace loadingShelf: boolean = false;
  @Trace loadingPicks: boolean = false;
  @Trace announcement: string = '';
  @Trace read: string = '';
  @Trace inbox: Inbox = { unread: 0, items: [] };
  @Trace favoritesMap: Map<string, boolean> = new Map();
  @Trace favoriteBusy: Set<string> = new Set();
  @Trace marksSignal: number = 0;
  @Trace pendingNotes: number = 0;
  @Trace noteIssues: boolean = false;
  @Trace trackSignal: number = 0;
  @Trace skipSignal: number = 0;
  readonly subtitles: SubtitleStore;
  readonly notes: Notes;
  readonly positions = new Map<number, number>();
  shelfCategory = 0;
  shelfShown = 48;
  private api: Client;
  private db: Store;
  private journal: Journal;
  private orders: Orders;
  private profile: Profile;
  private noticeId: number = 0;
  private listId: number = 0;
  private readingToday = false;
  private lastSummary = 0;
  private homeId: number = 0;
  private recentId: number = 0;
  private discoverId: number = 0;
  private shelfId: number = 0;
  private shelfEdits?: Set<string>;

  constructor(client: Client, profile: Profile, db: Store, journal: Journal) {
    this.api = client;
    this.cachedHome = new HomeCache(profile, db);
    this.subtitles = new SubtitleStore(client.owner, db);
    this.subtitleLines = this.subtitles.total();
    this.notes = new Notes(client, db, new NativeServices());
    this.notes.onChange = () => this.notesChanged();
    this.notesChanged();
    this.db = db;
    this.orders = new Orders(client.owner, db);
    this.profile = profile;
    this.announcement = profile.site.announcement?.trim() ?? '';
    this.read = db.read<string>(client.owner, 'prefs', 'readAnnouncement') ?? '';
    this.journal = journal;
    this.dailyGoal = db.read<number>(client.owner, 'prefs', 'daily') ?? 0;
    this.history = journal.history(48);
    this.library = db.read<string>(client.owner, 'prefs', 'library') ?? '';
  }

  private notesChanged(): void {
    const pending = this.notes.pending();
    this.pendingNotes = pending.length;
    this.noteIssues = pending.some(note => !!note.issue);
    this.marksSignal++;
  }

  updateProfile(profile: Profile): void {
    this.profile = profile;
    this.announcement = profile.site.announcement?.trim() ?? '';
  }

  setGoal(minutes: number): void {
    this.db.write(this.api.owner, 'prefs', 'daily', minutes);
    this.dailyGoal = minutes;
    this.refreshToday(true);
  }

  removeSubtitles(key?: string): void {
    this.subtitles.clear(key);
    this.subtitleLines = this.subtitles.total();
  }

  async refreshToday(force: boolean = false): Promise<void> {
    if (!this.dailyGoal || this.readingToday || (!force && Date.now() - this.lastSummary < 60000)) return;
    this.readingToday = true;
    this.lastSummary = Date.now();
    const day = dateKey(new Date());
    const zone = timeZone();
    const local = this.journal.dayTotal(day);
    if (this.todayLocal) this.todayMs = local;
    try {
      if (!this.online()) throw new NetworkError();
      const data = await this.api.get<Listening>('me/listening' + params({ days: '7', time_zone: zone }));
      this.todayMs = dailyWindow(data, day, zone, 7)[6].ms;
      this.summaryDay = day + '/' + zone;
      this.todayLocal = false;
    } catch (e) {
      if (!this.todayLocal && this.online() && unavailable(e as Error) && this.summaryDay === day + '/' + zone) return;
      this.todayMs = local;
      this.todayLocal = true;
    } finally {
      this.readingToday = false;
    }
  }

  markAnnouncement(): void {
    this.read = this.announcement;
    this.db.write(this.api.owner, 'prefs', 'readAnnouncement', this.read);
  }

  rememberCompletion(state: Completion): void {
    if (this.closed || !Number.isSafeInteger(state.revision) || state.revision < 0 ||
      typeof state.completed !== 'boolean') return;
    const prior = this.completions.get(state.item_id);
    if (prior && state.revision <= prior.revision) return;
    const next = new Map(this.completions);
    if (next.size >= 150) next.delete(Array.from(next.keys())[0]);
    next.set(state.item_id, state);
    this.completions = next;
  }

  async loadCompletion(item: string): Promise<void> {
    if (!this.online() || this.closed) return;
    const state = await this.api.get<Completion>('items/' + safeId(item) + '/completion');
    if (state.item_id === item) this.rememberCompletion(state);
  }

  get continued(): Book[] {
    if (!this.online() || this.usingCopies) {
      return offlineTitles(this.downloads?.list() ?? [], this.history, true)
        .filter((book: Book) => !this.library || book.library_id === this.library);
    }
    if (this.denied) return [];
    return continueBooks(this.history, this.library, this.recentReady ? this.recent : undefined);
  }

  get libraryName(): string {
    return this.libraries.find((v: Library) => v.library_id === this.library)?.name ?? '全部书库';
  }

  updateQueue(rows: Branch[]): void {
    this.conflicts = rows.filter((row: Branch) => !!row.conflict).length;
    const pending = new Map<string, Resume>();
    for (const row of rows) {
      if (!row.unsent && !row.conflict && !row.frozen) continue;
      const item = row.session.item_id;
      const latest = this.journal.recent(item);
      if (latest?.pending && row.session.branch_id === latest.branch) pending.set(item, latest);
    }
    this.unconfirmed = pending;
  }

  position(book: Book): number {
    const saved = this.unconfirmed.get(book.item_id);
    if (saved && (!book.media_version_id || saved.position.media_version_id === book.media_version_id)) {
      return saved.position.book_ms;
    }
    return book.card?.progress_ms ?? 0;
  }

  async start(): Promise<void> {
    this.started = true;
    this.refreshHome();
    this.notifications();
    if (!this.online()) return;
    await this.loadLibraries();
  }

  async loadLibraries(): Promise<void> {
    try {
      const list = await libraries(this.api);
      if (this.closed) return;
      this.libraries = list;
      if (this.library && !this.libraries.some((l: Library) => l.library_id === this.library)) this.setLibrary('');
    } catch {
      this.libraries = [];
    }
  }

  setLibrary(id: string): void {
    this.positions.clear();
    this.shelfShown = 48;
    this.shelfCategory = 0;
    this.library = id;
    this.db.write(this.api.owner, 'prefs', 'library', id);
    this.recent = [];
    this.recentReady = false;
    this.usingCopies = false;
    this.denied = false;
    this.picks = [];
    this.roaming = [];
    this.featured = undefined;
    this.selection = undefined;
    this.home = undefined;
    this.preview = undefined;
    this.loadedAt = 0;
    this.refreshHome();
    this.discover();
  }

  close(keepPreview: boolean): void {
    this.closed = true;
    this.homeId++;
    this.recentId++;
    this.noticeId++;
    this.discoverId++;
    this.shelfId++;
    this.listId++;
    if (!keepPreview) this.cachedHome.clear();
    this.notes.stop();
  }

  private warmCovers(books: Book[], large: boolean = false): void {
    const paths = new Set<string>();
    for (const b of books.slice(0, 4)) {
      const path = b.cover?.url;
      if (path && !paths.has(path)) {
        paths.add(path);
        this.warm?.(path, large && b === books[0], !large || b !== books[0]);
      }
    }
  }

  async refreshHome(force: boolean = true): Promise<void> {
    if (this.closed) return;
    const age = Date.now() - this.loadedAt;
    if (!force && (!this.started || this.busy || (age >= 0 && age < 30000))) return;
    const id = ++this.homeId;
    const read = ++this.recentId;
    this.refreshToday(force);
    this.history = this.journal.history(48);
    if (!this.online()) {
      this.preview = undefined;
      this.busy = false;
      this.error = '';
      return;
    }
    this.busy = true;
    this.error = '';
    this.loadedAt = 0;
    const library = this.library;
    const url = 'me/library-home' + params({ 'library_id': library, 'recent_limit': '12' });
    const recent = 'me/continue' + params({ 'library_id': library, 'limit': '12', 'preview': 'true' });
    let denied = false;
    const discard = (): void => {
      denied = true;
      this.denied = true;
      this.usingCopies = false;
      this.recent = [];
      this.home = undefined;
      this.preview = undefined;
      this.cachedHome.clear();
    };
    const card = this.api.get<Home>(url).then((home: Home) => {
      if (id !== this.homeId || denied) return;
      if (!Array.isArray(home.recently_added) || !home.counts) throw new Error('站点首页信息不完整');
      this.home = home;
      this.preview = undefined;
      this.warmCovers(home.recently_added);
      this.cachedHome.write(library, home);
    }).catch(async (e: Error) => {
      if (id !== this.homeId || denied) return;
      if (e instanceof ApiError && [401, 403, 410].includes(e.status)) {
        discard();
        this.error = explain(e);
        return;
      }
      if (!(e instanceof ApiError && [400, 404, 405, 501].includes(e.status))) {
        this.error = explain(e);
        return;
      }
      try {
        const page = await this.api.get<Page<Book>>(catalog({ library, limit: 12, audio: true }));
        if (id === this.homeId && !denied) {
          this.home = { recently_added: page.items, continue_series: [],
            counts: { readable_items: -1, in_progress_items: -1, completed_items: -1 } };
          this.preview = undefined;
          this.warmCovers(page.items);
        }
      } catch (failure) {
        if (id !== this.homeId) return;
        if (failure instanceof ApiError && [401, 403, 410].includes(failure.status)) discard();
        this.error = explain(failure as Error);
      }
    });
    const listening = this.api.get<Page<Entry>>(recent).then((page: Page<Entry>) => {
      if (read !== this.recentId || denied) return;
      this.recent = page.items.map((entry: Entry) => entryBook(entry));
      this.denied = false;
      this.recentReady = true;
      this.usingCopies = false;
      this.warmCovers(this.recent, true);
    }).catch((e: Error) => {
      if (read !== this.recentId || denied) return;
      this.usingCopies = !this.recentReady && unavailable(e);
      if (e instanceof ApiError && [403, 401, 410].includes(e.status)) {
        discard();
        this.recent = [];
      }
      this.error = explain(e);
    });
    if (!this.home && !this.preview) {
      this.preview = this.cachedHome.read(library);
      if (this.preview) this.warmCovers(this.preview.recently_added);
    }
    await Promise.all([card, listening]);
    if (id !== this.homeId) return;
    this.busy = false;
    if (denied) {
      this.recent = [];
      return;
    }
    if (!this.error) this.loadedAt = Date.now();
    const lead = this.recent[0] ?? this.home?.recently_added?.find((b: Book) => b.card?.has_audio !== false &&
      (!b.availability || b.availability === 'available'));
    if (lead && this.online() && !this.error) this.leadChanged?.(lead);
  }

  async moreRecent(): Promise<void> {
    const id = ++this.recentId;
    const path = 'me/continue' + params({ 'library_id': this.library, 'limit': '60', 'preview': 'true' });
    const entries = await allPages<Entry>(this.api, path);
    if (id !== this.recentId) return;
    this.recent = entries.map((e: Entry) => entryBook(e));
    this.recentReady = true;
    this.denied = false;
    this.usingCopies = false;
  }

  async notifications(): Promise<void> {
    const id = ++this.noticeId;
    if (!this.online()) return;
    try {
      const url = 'me/notifications/summary' + (this.profile.site.site_messages ? '?include_messages=true' : '');
      const inbox = await this.api.get<Inbox>(url);
      if (id === this.noticeId) this.inbox = inbox;
    } catch {
      // The notification summary was added after the library endpoints.
    }
  }

  async discover(): Promise<void> {
    const id = ++this.discoverId;
    this.paging = false;
    this.moreError = '';
    this.nextPicks = false;
    if (!this.online()) {
      this.loadingPicks = false;
      return;
    }
    this.loadingPicks = true;
    this.discoverError = '';
    try {
      const feed = new Discovery(this.api, this.library);
      await feed.load();
      if (id !== this.discoverId) return;
      this.selection = feed;
      this.unheard = feed.unheard;
      this.nextPicks = feed.more;
      this.roaming = feed.roaming;
      this.picks = feed.items;
    } catch (e) {
      if (id === this.discoverId) {
        this.discoverError = explain(e as Error);
        this.picks = [];
        this.roaming = [];
        this.selection = undefined;
      }
    } finally {
      if (id === this.discoverId) this.loadingPicks = false;
    }
  }

  async morePicks(): Promise<void> {
    const feed = this.selection;
    if (!feed?.more || this.loadingPicks || this.paging || !this.online()) return;
    const id = this.discoverId;
    this.paging = true;
    this.moreError = '';
    try {
      await feed.next();
      if (id !== this.discoverId || this.selection !== feed) return;
      this.nextPicks = feed.more;
      this.roaming = feed.roaming;
      this.picks = feed.items;
    } catch (e) {
      if (id === this.discoverId) this.moreError = explain(e as Error);
    } finally {
      if (id === this.discoverId) this.paging = false;
    }
  }

  async shelf(index: number): Promise<void> {
    const id = ++this.shelfId;
    const edits = new Set<string>();
    this.shelfEdits = index === 1 ? edits : undefined;
    this.shelfError = '';
    this.loadingShelf = true;
    try {
      if (!this.online() && index !== 2) return;
      if (index === 0) await this.moreRecent();
      if (index === 1) {
        const books = await favorites(this.api);
        if (id !== this.shelfId) return;
        // Reconcile the full remote list, but keep any changes confirmed
        // while its pages were loading and don't flicker pending buttons.
        const latest = this.favoriteBooks.filter((v: Book) => edits.has(v.item_id));
        this.favoriteBooks = latest.concat(books.filter((v: Book) => !edits.has(v.item_id)));
        const state = new Map<string, boolean>();
        this.favoritesMap.forEach((_v: boolean, key: string) => { state.set(key, false); });
        this.favoriteBooks.forEach((v: Book) => { state.set(v.item_id, true); });
        this.favoriteBusy.forEach((key: string) => { state.set(key, !!this.favoritesMap.get(key)); });
        this.favoritesMap = state;
      }
      if (index === 2) await this.lists(true);
    } catch (e) {
      if (id === this.shelfId) this.shelfError = explain(e as Error);
    } finally {
      if (id === this.shelfId) {
        this.loadingShelf = false;
        this.shelfEdits = undefined;
      }
    }
  }

  favorite(book: Book): boolean {
    return isFavorite(book, this.favoritesMap);
  }

  async toggle(book: Book): Promise<boolean> {
    const id = safeId(book.item_id);
    const before = this.favorite(book);
    if (this.favoriteBusy.has(id)) return before;
    this.favoriteBusy.add(id);
    this.favoritesMap.set(id, !before);
    try {
      await this.api.json<Object>(before ? 'DELETE' : 'PUT', 'me/shelf/' + id);
      this.shelfEdits?.add(id);
      const keep = this.favoriteBooks.filter((it: Book) => it.item_id !== id);
      this.favoriteBooks = before ? keep : [book].concat(keep);
      return !before;
    } catch (e) {
      this.favoritesMap.set(id, before);
      throw e as Error;
    } finally {
      this.favoriteBusy.delete(id);
    }
  }

  private offlineLists(id?: string): Collection[] {
    const files = this.downloads;
    return files ? this.orders.available(files.list(), (item: string) => files.cached(item), id) : [];
  }

  private rememberOrder(list: Collection): void {
    try {
      this.orders.remember(list);
    } catch {
      // A cache write failure must not turn a successful remote edit into a second edit.
    }
  }

  async lists(allowLocal: boolean = false): Promise<void> {
    const id = ++this.listId;
    try {
      if (!this.online()) throw new NetworkError();
      const rows = await allPages<Collection>(this.api, collectionPath());
      if (id !== this.listId) return;
      this.localLists = false;
      this.collections = rows.filter((list: Collection) =>
        !!list.name && list.collection_id !== '00000000-0000-0000-0000-000000000000');
      try { this.orders.retain(this.collections); } catch {}
    } catch (e) {
      if (id !== this.listId) return;
      if (!allowLocal || !unavailable(e as Error)) throw e as Error;
      this.collections = this.offlineLists();
      this.localLists = true;
    }
  }

  async list(id: string, allowLocal: boolean = false): Promise<Collection> {
    try {
      if (!this.online()) throw new NetworkError();
      const page = await this.api.get<Page<Collection>>(collectionPath(id));
      const list = page.items.find((v: Collection) => v.collection_id === id);
      if (!list?.name || !Array.isArray(list.items)) {
        this.orders.forget(id);
        throw new Error('没有找到这个书单');
      }
      this.rememberOrder(list);
      return list;
    } catch (e) {
      if (e instanceof ApiError && [403, 404, 410].includes(e.status)) this.orders.forget(id);
      if (!allowLocal || !unavailable(e as Error)) throw e as Error;
      const local = this.offlineLists(id)[0];
      if (!local) throw new Error('书单里没有可离线收听的书，请联网后重试');
      return local;
    }
  }

  async saveList(list: Collection, name: string, entries: Entry[]): Promise<void> {
    if (list.local || !this.online()) throw new Error('请连接站点后再编辑书单');
    const body = collectionBody(list, name, entries, !!this.profile.site.collection_tracks);
    const saved = await this.api.json<Collection>('PUT', 'me/collections/' + safeId(list.collection_id), body, randomId());
    if (!Number.isSafeInteger(saved.revision) || saved.revision < list.revision) throw new Error('书单修订号无效，请刷新后重试');
    this.listId++;
    const summary: Collection = { collection_id: list.collection_id, name: name.trim(), revision: saved.revision,
      item_count: entries.length, track_count: entries.filter((entry: Entry) => !!(entry.track || entry.source_track_id)).length };
    this.rememberOrder({ collection_id: list.collection_id, name: name.trim(), revision: saved.revision, items: entries });
    this.collections = [summary].concat(this.collections.filter((v: Collection) => v.collection_id !== list.collection_id));
    this.lists().catch(() => {});
  }

  async append(list: Collection, entries: Entry[]): Promise<number> {
    let current = list.revision === 0 ? list : await this.list(list.collection_id);
    const wanted = missingEntries(current.items ?? [], entries);
    let added = 0;
    do {
      if (added && added < wanted.length) current = await this.list(list.collection_id);
      const chunk = wanted.slice(added, added + 384);
      if (chunk.length === 0 && current.revision) break;
      try {
        await this.saveList(current, current.name ?? '', (current.items ?? []).concat(chunk));
      } catch (e) {
        if (added) throw new Error('已添加 ' + added + ' 项，请刷新后继续');
        throw e as Error;
      }
      added += chunk.length;
    } while (added < wanted.length);
    return added;
  }

  async deleteList(list: Collection): Promise<void> {
    if (list.local || !this.online()) throw new Error('请连接站点后再编辑书单');
    await this.api.json<Object>('DELETE', 'me/collections/' + safeId(list.collection_id) +
      '?expected_revision=' + list.revision + '&include_tracks=true');
    this.listId++;
    this.orders.forget(list.collection_id);
    this.collections = this.collections.filter((v: Collection) => v.collection_id !== list.collection_id);
  }

  async hide(book: Book): Promise<void> {
    if (!book.recent_revision) throw new Error('请刷新最近在听后重试');
    await this.api.json<Object>('DELETE', 'me/recent/' + safeId(book.item_id) +
      '?shelf=in_progress&revision=' + book.recent_revision);
    this.recentId++;
    this.recent = this.recent.filter((v: Book) => v.item_id !== book.item_id);
  }

  async marks(book: Book): Promise<Bookmark[]> {
    if (!this.online()) return this.notes.marks(book.item_id);
    try {
      return await this.notes.refresh(book);
    } catch (e) {
      if (e instanceof ApiError && [401, 403, 404].includes(e.status)) throw e as Error;
      const cached = this.notes.marks(book.item_id);
      if (cached.length) return cached;
      throw e as Error;
    }
  }
}
