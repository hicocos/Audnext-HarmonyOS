import { NowPlaying } from './Player';
import { Resume } from './Sync';
import { clock } from './Timeline';

export interface CardView {
  title: string;
  detail: string;
  playing: boolean;
  active: boolean;
  canMark: boolean;
  progress: number;
  accent: string;
  dark: boolean;
  ticket: string;
  imageName: string;
  formImages?: Record<string, number>;
}

export interface CardAction {
  command: string;
  formId: string;
  ticket: string;
}

export function cardView(audio: NowPlaying, signedIn: boolean, recent: Resume | undefined, hidden: boolean,
  dark: boolean, accent: string): CardView {
  const book = signedIn ? audio.book ?? recent?.book : undefined;
  const active = !!(signedIn && audio.book && audio.message !== '已听完');
  const playing = active && audio.requested;
  const at = active ? audio.position : recent?.position.book_ms ?? 0;
  const duration = active ? audio.duration : book?.duration_ms ?? 0;
  let detail = signedIn ? '打开书库，选择一本书' : '连接 Audnext 站点后收听';
  if (book && hidden) detail = playing ? '正在收听' : '打开播放器';
  else if (active) {
    const chapter = audio.chapter?.title;
    detail = audio.error ? '暂时无法播放' : audio.loading ? '正在加载…' :
      chapter && chapter !== book?.title ? chapter : playing ? '正在收听' : '继续收听';
  } else if (book) detail = '继续收听  ·  ' + clock(at);
  const progress = !hidden && book && duration > 0 ? Math.min(100, Math.max(0, Math.floor(at * 100 / duration))) : 0;
  return {
    title: book && !hidden ? book.title.slice(0, 160) : 'Audnext', detail: detail.slice(0, 160),
    active, playing, canMark: active && !audio.loading && !audio.error && duration > 0 && at < duration,
    progress, accent, dark, ticket: '', imageName: ''
  };
}

export function acceptsCard(action: CardAction, ids: string[], view?: CardView): boolean {
  if (!view?.ticket || action.ticket !== view.ticket || !ids.includes(action.formId)) return false;
  if (action.command === 'resume') return !view.active;
  if (!view.active) return false;
  if (action.command === 'play') return !view.playing;
  if (action.command === 'pause') return view.playing;
  if (action.command === 'mark') return view.canMark;
  return action.command === 'back' || action.command === 'forward';
}
