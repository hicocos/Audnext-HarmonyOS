import { formBindingData, formProvider } from '@kit.FormKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { common } from '@kit.AbilityKit';
import { image } from '@kit.ImageKit';
import { acceptsCard, CardAction, cardView, CardView } from '../core/Cards';
import { emptyPlayer, NowPlaying } from '../core/Player';
import { Store } from '../core/Store';
import { Resume } from '../core/Sync';
import { Artworks } from './Artwork';
import { frame } from '../core/Portrait';
import { cropAvatar } from './Portrait';
import { randomId } from './Network';

interface SavedTicket {
  item: string;
  ticket: string;
}

// FormExtensionAbility is a separate process. Watch its ID directory instead
// of polling the launcher or persisting a second copy of the reader's books.
export class DesktopCards {
  private root: string;
  private cache: string;
  private db: Store;
  private watcher?: fs.Watcher;
  private ids: string[] = [];
  private update: () => void;
  private stamp = '';
  private scope = '';
  private view?: CardView;
  private cover = '';
  private jpeg?: ArrayBuffer;
  private imageKey = '';
  private reading = false;
  private epoch = 0;
  private retry = -1;
  private serial: Promise<void> = Promise.resolve();
  private lastMark: number = 0;

  constructor(context: common.UIAbilityContext, db: Store, update: () => void) {
    this.root = context.filesDir + '/reader-cards';
    this.cache = context.cacheDir;
    this.db = db;
    this.update = update;
    try {
      if (!fs.accessSync(this.root)) fs.mkdirSync(this.root, true);
      // IN_CLOSE_WRITE | IN_DELETE
      this.watcher = fs.createWatcher(this.root, 0x208, () => {
        clearTimeout(this.retry);
        this.retry = setTimeout(() => this.refresh(), 160);
      });
      this.watcher.start();
    } catch {}
  }

  refresh(): void {
    try {
      this.ids = fs.listFileSync(this.root).filter((name: string) => /^[0-9]{1,24}$/.test(name));
      this.stamp = '';
      if (this.ids.length) this.update();
      else this.reset();
    } catch {}
  }

  private reset(): void {
    this.scope = '';
    this.view = undefined;
    this.cover = '';
    this.jpeg = undefined;
    this.imageKey = '';
    this.epoch++;
  }

  private ticket(owner: string, item: string, active: boolean, scope: string): string {
    if (!owner || !item) return '';
    if (this.scope === scope && this.view?.ticket) return this.view.ticket;
    if (active) return randomId();
    const prior = this.db.read<SavedTicket>(owner, 'prefs', 'desktopResume');
    if (prior?.item === item) return prior.ticket;
    const next: SavedTicket = { item, ticket: randomId() };
    this.db.write(owner, 'prefs', 'desktopResume', next);
    return next.ticket;
  }

  show(owner: string, state: NowPlaying, recent: Resume | undefined, hidden: boolean, dark: boolean,
    accent: string, art?: Artworks): void {
    if (!this.ids.length) return;
    try {
      const audio = state.message === '已听完' ? emptyPlayer() : state;
      const view = cardView(audio, !!owner, recent, hidden, dark, accent);
      const book = audio.book ?? recent?.book;
      const item = book && owner ? book.item_id + '/' + (book.media_version_id ?? '') : '';
      const scope = JSON.stringify([owner, item, view.active, audio.chapter?.chapter_id, hidden]);
      view.ticket = this.ticket(owner, item, view.active, scope);
      this.scope = scope;
      this.view = view;
      const cover = !hidden && book && owner ? book.cover?.url ?? '' : '';
      if (cover !== this.cover) {
        this.cover = cover;
        this.jpeg = undefined;
        this.imageKey = '';
        this.reading = false;
      }
      this.render();
      if (cover && art && view.active && !this.reading && !this.jpeg) {
        this.reading = true;
        this.readCover(art, cover).catch(() => {});
      }
    } catch {
      // A desktop failure cannot interrupt playback or progress recording.
    }
  }

  private async readCover(art: Artworks, cover: string): Promise<void> {
    // Reuse the in-memory playback cover. A card cannot initiate a site request.
    const image = await art.load(cover, true, true);
    if (image && this.cover === cover) await this.received(cover, image.pixels);
  }

  async received(cover: string, pixels: image.PixelMap): Promise<void> {
    if (!this.ids.length || this.cover !== cover || !cover || this.jpeg) return;
    const scope = this.scope;
    const size = (await pixels.getImageInfo()).size;
    const data = await cropAvatar({ pixels, width: size.width, height: size.height },
      frame(size.width, size.height));
    if (this.scope !== scope || this.cover !== cover || this.jpeg) return;
    this.jpeg = data;
    this.imageKey = randomId() + '.jpg';
    this.render();
  }

  private render(): void {
    const view = this.view;
    if (!view) return;
    view.imageName = this.imageKey;
    const stamp = JSON.stringify(view);
    if (stamp === this.stamp) return;
    this.stamp = stamp;
    const epoch = ++this.epoch;
    const data = this.jpeg;
    const ids = this.ids;
    this.serial = this.serial.then(async () => {
      if (epoch !== this.epoch) return;
      await Promise.all(ids.map(async (id: string) => {
        try {
          await this.send(id, view, data);
        } catch {
          if (epoch === this.epoch) this.stamp = '';
        }
      }));
    }).catch(() => {});
  }

  private async send(id: string, view: CardView, jpeg?: ArrayBuffer): Promise<void> {
    const payload: CardView = { title: view.title, detail: view.detail, playing: view.playing, active: view.active,
      canMark: view.canMark, progress: view.progress, dark: view.dark, accent: view.accent,
      ticket: view.ticket, imageName: '' };
    let file: fs.File | undefined;
    try {
      if (jpeg && view.imageName) {
        try {
          // Keep the descriptor live through updateForm, unlink before writing any image bytes.
          const path = this.cache + '/card-' + randomId();
          file = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE);
          fs.unlinkSync(path);
          if (fs.writeSync(file.fd, jpeg) === jpeg.byteLength) {
            payload.imageName = view.imageName;
            const fds: Record<string, number> = {};
            fds[view.imageName] = file.fd;
            payload.formImages = fds;
          }
        } catch {}
      }
      await formProvider.updateForm(id, formBindingData.createFormBindingData(payload));
    } finally {
      if (file) fs.closeSync(file);
    }
  }

  accepts(action: CardAction): boolean {
    if (!acceptsCard(action, this.ids, this.view)) return false;
    if (action.command !== 'mark') return true;
    if (Date.now() - this.lastMark < 800) return false;
    this.lastMark = Date.now();
    return true;
  }

  clear(owner: string): void {
    this.reset();
    if (owner) {
      try { this.db.remove(owner, 'prefs', 'desktopResume'); } catch {}
    }
    this.stamp = '';
    this.show('', emptyPlayer(), undefined, true, false, '#00695C');
  }

  async close(): Promise<void> {
    clearTimeout(this.retry);
    try { this.watcher?.stop(); } catch {}
    await this.serial;
    this.reset();
  }
}
