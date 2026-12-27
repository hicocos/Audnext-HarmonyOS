import { Store } from './Store';
import { Profile, ownerKey } from './Models';

export class Preferences {
  homeActions?: string[];
  sidePlayer: boolean = true;
  liquid: boolean = true;
  background: number = 2;
  mode: number = 0;
  accent: number = 0;
  black: boolean = false;
  solid: boolean = false;
  reduce: boolean = false;
  soundLight: boolean = true;
  bedtime: boolean = false;
  back: number = 15;
  forward: number = 15;
  speed: number = 1;
  rewind: number = 0;
  fade: number = 0;
  finishChapter: boolean = false;
  lastTimer: number = 30;
  repeatCount: number = 3;
  playback: string = 'auto';
  grid: boolean = true;
  systemEffects: boolean = false;
  effect: string = 'original';
  skipSilence: boolean = false;
  volume: number = 100;
  remaining: boolean = true;
  recent: boolean = false;
  gestures: boolean = true;
  font: number = 0;
  automatic: boolean = true;
  mixAudio: boolean = false;
  awake: boolean = false;
  captionSize: number = 19;
  updates: boolean = true;
  privateWidget: boolean = false;
  preferLocal: boolean = true;
  wifiOnly: boolean = false;
  downloadSort: number = 0;
}

const DEVICE = '@device';
const BOX = 'settings';

function shared(target: Preferences, device: Preferences): Preferences {
  target.liquid = device.liquid;
  target.solid = device.solid;
  target.background = device.background;
  target.reduce = device.reduce;
  target.soundLight = device.soundLight;
  target.updates = device.updates;
  return target;
}

function complete(stored?: Preferences): Preferences {
  const prefs = Object.assign(new Preferences(), stored ?? {});
  if (![0, 1, 2].includes(prefs.background)) prefs.background = 2;
  if (prefs.homeActions) prefs.homeActions = prefs.homeActions.filter(v => v !== 'queue');
  return prefs;
}

// Before 0.0.2 there was one settings document. Give each previously saved
// profile an independent copy, including choices the reader made offline.
export function migratePreferences(db: Store): void {
  if (db.read<number>(DEVICE, BOX, 'profilesVersion') === 2) return;
  const previous = db.read<Preferences>(DEVICE, BOX, 'appearance');
  const profiles = db.list<Profile>(DEVICE, 'profiles');
  db.transaction(() => {
    if (previous || profiles.length) {
      const legacy = complete(previous);
      legacy.wifiOnly = previous?.wifiOnly ?? true;
      legacy.updates = previous?.updates ?? false;
      legacy.captionSize = previous?.captionSize ?? 21;
      for (const profile of profiles) {
        const owner = ownerKey(profile);
        if (!db.read<Preferences>(owner, BOX, 'reader')) db.write(owner, BOX, 'reader', legacy);
      }
      const login = shared(new Preferences(), legacy);
      login.mode = legacy.mode;
      login.accent = legacy.accent;
      login.font = legacy.font;
      login.black = legacy.black;
      db.write(DEVICE, BOX, 'appearance', login);
    }
    db.write(DEVICE, BOX, 'profilesVersion', 2);
  });
}

export function readPreferences(db?: Store, owner?: string): Preferences {
  const device = complete(db?.read<Preferences>(DEVICE, BOX, 'appearance'));
  if (!owner) return device;
  const saved = db?.read<Preferences>(owner, BOX, 'reader');
  return saved ? shared(complete(saved), device) : device;
}

export function savePreferences(db: Store, owner: string | undefined, value: Preferences): void {
  if (!owner) {
    db.write(DEVICE, BOX, 'appearance', value);
    return;
  }
  db.transaction(() => {
    db.write(owner, BOX, 'reader', value);
    const device = readPreferences(db);
    db.write(DEVICE, BOX, 'appearance', shared(device, value));
  });
}
