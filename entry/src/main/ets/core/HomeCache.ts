import { Book, Home, Profile, ownerKey } from './Models';
import { Store } from './Store';

interface SavedHome {
  library: string;
  at: number;
  preview: Home;
}

const BOX = 'homePreview';
const MAX_AGE = 12 * 60 * 60 * 1000;

function displayCard(value: Book): Book {
  const book: Book = { item_id: value.item_id, title: value.title, media_version_id: value.media_version_id,
    library_id: value.library_id, availability: value.availability, cover: value.cover,
    authors: value.authors?.map(p => ({ id: p.id, name: p.name })), narrators: value.narrators?.map(p => ({ id: p.id, name: p.name })) };
  if (value.card) book.card = { authors: value.card.authors, narrators: value.card.narrators };
  return book;
}

// The preview is for display only. Never restore grants, progress, playback
// targets or recommended continuations from a previous connection.
export class HomeCache {
  private owner: string;
  private db: Store;

  constructor(profile: Profile, db: Store) {
    this.owner = ownerKey(profile);
    this.db = db;
  }

  read(library: string, now: number = Date.now()): Home | undefined {
    try {
      const data = this.db.read<SavedHome>(this.owner, BOX, library);
      if (!data) return undefined;
      if (data.library === library && now >= data.at && now - data.at < MAX_AGE &&
        data.preview.counts && Array.isArray(data.preview.recently_added)) return data.preview;
      this.db.remove(this.owner, BOX, library);
    } catch {}
    return undefined;
  }

  write(library: string, home: Home, now: number = Date.now()): void {
    try {
      const preview: Home = { counts: home.counts, recently_added: home.recently_added.slice(0, 12).map(displayCard),
        continue_series: [] };
      const saved: SavedHome = { library, at: now, preview };
      // Three UTF-8 bytes per UTF-16 code unit is a safe upper bound.
      if (!home.counts || JSON.stringify(saved).length * 3 > 256 * 1024) {
        this.db.remove(this.owner, BOX, library);
        return;
      }
      this.db.transaction(() => {
        this.db.write(this.owner, BOX, library, saved, now);
        const old = this.db.ranked<SavedHome>(this.owner, BOX, 0, -1, 6);
        for (const item of old) this.db.remove(this.owner, BOX, item.library);
      });
    } catch {}
  }

  clear(): void {
    try { this.db.removeBox(this.owner, BOX); } catch {}
  }
}
