import { SleepHistory, sleepSetting } from './Sleep';
import { Practice } from './Practice';
import { Book, Bookmark } from '../core/Models';
import { NowPlaying } from '../core/Player';
import { SkipSettings } from '../core/SkipStore';
import { explain } from '../core/Site';
import { clock } from '../core/Timeline';
import { r } from '../model/Reader';
import { SpeedOptions, SoundPanel } from './Sound';
import { action, caption, pill } from './Theme';
import { failure, hint, link, loading, navRow, section, Segments, switchRow } from './Common';
import { option, ReaderSheet } from './Drawer';
import { Chapters } from './Chapters';
import { QueueDirectory } from './Queue';

interface SkipRowArgs {
  name: string;
  value: number;
  sample: number;
  change: (value: number) => void;
}

interface MoreArgs {
  book: Book;
}

interface BookmarksArgs {
  book: Book;
}

const panels: Record<string, string> = {
  'speed': '播放倍速', 'timer': '睡眠定时', 'sound': '音效', 'more': '更多操作', 'repeat': '片段复听',
  'skip': '跳过片头片尾', 'source': '播放来源', 'bookmarks': '书签', 'chapters': '目录'
};

export function playerPanel(key: string): boolean {
  return !!panels[key];
}

export const modes: string[] = ['auto', 'direct_only', 'hls'];
export const modeNames: string[] = ['自动选择', '仅原音直放', '优先转码'];
const modeNotes: string[] = ['优先直放，必要时重封装或转码', '整本书都能直接播放时才起播', '使用 HLS，适合格式不兼容或原音频过大的书'];

@Builder
export function playbackChoices(reopen: boolean = false) {
  if (reopen && r.audio.book && r.playableCopy(r.audio.book)) {
    option({ text: '本机副本', selected: r.audio.mode === 'offline', choose: () => {
      if (r.audio.book) {
        r.panel = '';
        r.player?.switchSource('offline');
      }
    }, detail: '直接播放已校验的离线音频' })
  }
  ForEach(modes, (mode: string, i: number) => {
    option({ text: modeNames[i], selected: (!reopen || r.audio.mode !== 'offline') && r.prefs.playback === mode, choose: () => {
      r.settings(p => { p.playback = mode; });
      if (reopen && r.audio.book) {
        r.panel = '';
        r.player?.switchSource('online');
      }
    }, detail: modeNotes[i] })
  }, (mode: string) => mode)
}

@Builder
export function fadeOptions() {
  Text('睡眠定时结束前淡出').fontSize(14).fontColor(r.p.muted).margin(9)
  Segments({ labels: ['关闭', '10 秒', '30 秒', '60 秒', '120 秒'], index: [0, 10, 30, 60, 120].indexOf(r.prefs.fade),
    choose: (i: number) => r.settings(p => { p.fade = [0, 10, 30, 60, 120][i]; }) })
  Row().height(9)
}

@ComponentV2
export struct PlayerPanel {
  @Param @Require state: NowPlaying;
  @Param @Require panel: string;
  @Local minutes: string = String(r.prefs.lastTimer);
  @Local numberOfChapters: string = '3';
  @Local timerPrompt: string = '';
  @Local timerStart: number = 0;
  @Local marks: Bookmark[] = [];
  @Local issue: string = '';
  @Local fetching: boolean = false;
  @Local intro: number = 0;
  @Local outro: number = 0;
  @Local revision: number = 0;
  @Local elapsed: number = 0;
  @Local duration: number = 0;
  private edited = false;
  private skipBook = '';
  @Local saving: boolean = false;
  private request = 0;

  aboutToAppear(): void {
    this.prepare();
  }

  aboutToDisappear(): void { this.request++; }

  @Computed
  get current(): string {
    return (this.state.book?.item_id ?? '') + '/' + (this.state.book?.media_version_id ?? '') + '/' + r.foregroundId;
  }

  @Monitor('panel', 'current')
  prepare(): void {
    this.request++;
    this.timerPrompt = '';
    this.issue = '';
    this.fetching = false;
    this.marks = [];
    const book = this.state.book;
    if (this.panel === 'more' && book && r.connected && r.profile?.site.web_download !== false &&
      !r.profile?.site.maintenance && !r.local(book.item_id)) {
      r.detail(book.item_id).catch(() => {});
    }
    if (this.panel === 'skip' && book) {
      const key = book.item_id + '/' + book.media_version_id;
      if (key !== this.skipBook) {
        this.skipBook = key;
        const chapter = this.state.chapter;
        this.elapsed = chapter ? Math.max(0, this.state.position - chapter.start_ms) : 0;
        this.duration = chapter ? chapter.end_ms - chapter.start_ms : 0;
        this.edited = false;
      }
      if (!this.edited) this.readSkip();
    } else this.skipBook = '';
    if (this.panel === 'bookmarks' || this.panel === 'chapters' && !this.state.queueSize) this.readMarks();
  }

  private async readMarks(): Promise<void> {
    const book = this.state.book;
    if (!book || !r.books) return;
    const id = ++this.request;
    this.issue = '';
    this.fetching = true;
    try {
      const marks = await r.books.marks(book);
      if (id === this.request) this.marks = marks;
    } catch (e) {
      if (id === this.request) this.issue = explain(e as Error);
    } finally {
      if (id === this.request) this.fetching = false;
    }
  }

  private showSkip(settings?: SkipSettings): void {
    this.intro = settings?.intro_seconds ?? 0;
    this.outro = settings?.outro_seconds ?? 0;
    this.revision = settings?.revision ?? 0;
  }

  private async readSkip(): Promise<void> {
    const item = this.state.book?.item_id;
    const skips = r.skips;
    if (!item || !skips) return;
    const id = ++this.request;
    this.showSkip(skips.value(item));
    this.issue = '';
    if (!r.connected || skips.pending(item)) {
      this.issue = '联网后同步本机修改。';
      return;
    }
    try {
      const value = await skips.refresh(item);
      if (id === this.request && !this.edited && r.skips === skips) this.showSkip(value);
    } catch {
      if (id === this.request) this.issue = '暂时无法读取站点设置，正在使用本机设置。';
    }
  }

  private async saveSkip(): Promise<void> {
    const skips = r.skips;
    if (!this.state.book || !skips || this.saving) return;
    const id = ++this.request;
    const item = this.state.book.item_id;
    this.saving = true;
    try {
      const result = await skips.save({ item_id: item, revision: this.revision,
        intro_seconds: this.intro, outro_seconds: this.outro });
      if (r.skips !== skips || id !== this.request || r.panel !== 'skip') return;
      if (result === 'conflict') {
        this.edited = false;
        this.showSkip(skips.value(item));
        this.issue = '其他设备已修改设置，已读取最新值，请重新确认。';
        return;
      }
      r.message(result === 'saved' ? '本专辑的跳过设置已同步' :
        result === 'local' ? '已保存到本机，本站暂不支持同步' : '已保存到本机，联网后同步');
      r.panel = '';
    } catch (e) {
      if (id === this.request && r.skips === skips) r.message(explain(e as Error));
    } finally {
      this.saving = false;
    }
  }

  private timer(minutes: number, chapters: number = 0): void {
    this.timerPrompt = '';
    if (minutes) r.settings(p => { p.lastTimer = minutes; });
    r.player?.sleep(minutes, chapters);
    r.seconds = Math.round(minutes * 60);
    if (minutes > 0) {
      this.timerStart++;
      return;
    }
    r.panel = '';
    r.message(chapters && this.state.singleTrack ?
      '听完 ' + Math.min(chapters, this.state.queueSize - this.state.queueIndex) + ' 条后暂停' : chapters ?
      (chapters === 1 ? '本章结束后暂停' : chapters + ' 章后暂停') : '已取消定时');
  }

  private get units(): string {
    return this.state.singleTrack ? this.state.queueTitle === '收藏连播' ? '按收藏音频' : '按书单选集' : '按章节';
  }

  private customTimer(): void {
    const isTime = this.timerPrompt === 'time';
    const n = Number(isTime ? this.minutes : this.numberOfChapters);
    if (!Number.isInteger(n) || n < 1 || n > (isTime ? 360 : 99)) {
      r.message(isTime ? '请输入 1 到 360 分钟' : this.state.singleTrack ? '请输入 1 到 99 条' : '请输入 1 到 99 章');
      return;
    }
    this.timer(isTime ? n : 0, isTime ? 0 : n);
  }

  @Builder
  timerEntry() {
    ReaderSheet({ title: this.timerPrompt === 'time' ? '定时播放' : this.units + '定时',
      dismiss: () => { this.timerPrompt = ''; } }) {
      Row({ space: 10 }) {
        TextInput({ text: this.timerPrompt === 'time' ? this.minutes : this.numberOfChapters,
          placeholder: this.timerPrompt === 'time' ? '1 至 360 分钟' : '1 至 99' })
          .type(InputType.Number).maxLength(this.timerPrompt === 'time' ? 3 : 2).height(52).layoutWeight(1)
          .fontSize(18).fontColor(r.p.ink).placeholderColor(r.p.muted).backgroundColor(r.p.light).defaultFocus(true)
          .onChange((text: string) => {
            if (this.timerPrompt === 'time') this.minutes = text;
            else this.numberOfChapters = text;
          }).onSubmit(() => this.customTimer())
        Text(this.timerPrompt === 'time' ? '分钟' : this.state.singleTrack ? '条' : '章').fontSize(15).fontColor(r.p.ink)
      }.width('100%').padding({ top: 8, bottom: 9 })
      if (this.timerPrompt !== 'time') {
        caption({ text: this.state.singleTrack ? '从当前音频算起' : '从当前章节算起', color: r.p.muted })
      }
      Row({ space: 10 }) {
        Button('取消').layoutWeight(1).height(46).fontColor(r.p.ink).backgroundColor(r.p.light)
          .onClick(() => { this.timerPrompt = ''; })
        Button('开始定时').layoutWeight(1).height(46).fontColor(r.p.onPrimary).backgroundColor(r.p.primary)
          .onClick(() => this.customTimer())
      }.width('100%').margin({ top: 18 })
    }
  }

  @Builder
  sleep() {
    if (this.state.timerAt || this.state.timerEnd || this.state.timerItems) {
      Column({ space: 4 }) {
        Row() {
          Text(this.state.timerAt ? '剩余 ' + clock(r.seconds * 1000) :
            this.state.timerItems ? '听完 ' + this.state.timerItems + ' 条后暂停' : '听至 ' + clock(this.state.timerEnd))
            .fontSize(17).fontWeight(700).fontColor(r.p.primary).layoutWeight(1)
          link({ label: '取消定时', tap: () => this.timer(0) })
        }.width('100%')
        if (this.state.timerAt) {
          switchRow({ title: '到时播完本章再停', checked: r.prefs.finishChapter,
            toggle: (v: boolean) => r.settings(p => { p.finishChapter = v; }) })
          Row({ space: 7 }) {
            ForEach([5, 10, 15], (m: number) => {
              Button('+ ' + m + ' 分钟').fontSize(14).layoutWeight(1).fontColor(r.p.primary)
                .backgroundColor(r.p.surface).onClick(() => {
                  r.player?.extendTimer(m);
                  r.seconds += m * 60;
                })
            }, (m: number) => String(m))
          }.width('100%')
        } else if (this.state.timerItems) {
          if (this.state.queueIndex + this.state.timerItems < this.state.queueSize) {
            link({ label: '再听一条', tap: () => r.player?.extendTimer(0) })
          }
        } else {
          caption({ text: '将在全书 ' + clock(this.state.timerEnd) + ' 处暂停', color: r.p.ink })
          if (this.state.timerEnd < this.state.duration) {
            link({ label: '再听一章', tap: () => r.player?.extendTimer(0) })
          }
        }
      }.width('100%').alignItems(HorizontalAlign.Start).padding(14).backgroundColor(r.p.selected).borderRadius(20)
    }

    if (r.rememberSleep && r.sleepRecord && !this.state.timerAt && !this.state.timerEnd && !this.state.timerItems) {
      SleepHistory({ record: r.sleepRecord })
    }
    section({ title: '按时间' })
    Row({ space: 9 }) {
      ForEach([15, 30, 60], (m: number) => {
        Button(m + ' 分钟').fontSize(15).layoutWeight(1).fontColor(r.p.primary)
          .backgroundColor(r.p.selected).height(45).onClick(() => this.timer(m))
      }, (m: number) => String(m))
    }.width('100%')
    navRow({ icon: $r('app.media.ic_schedule'), name: '自定义时长', detail: '1 至 360 分钟',
      tap: () => { this.minutes = String(r.prefs.lastTimer); this.timerPrompt = 'time'; } })
    if (![15, 30, 60].includes(r.prefs.lastTimer)) {
      link({ label: '沿用上次的 ' + r.prefs.lastTimer + ' 分钟', tap: () => this.timer(r.prefs.lastTimer) })
    }
    fadeOptions()
    switchRow({ title: '睡前模式', checked: r.prefs.bedtime, toggle: (v: boolean) => r.settings(p => { p.bedtime = v; }) })
    section({ title: this.units })
    caption({ text: this.state.repeatA >= 0 ? '按集定时将结束片段复听。' :
      this.state.singleTrack ? '含当前音频' : '含当前章', color: r.p.muted })
    Row({ space: 7 }) {
      ForEach([1, 2, 3, 5], (n: number) => {
        Button(this.state.singleTrack ? (n === 1 ? '本条' : n + ' 条') : n === 1 ? '本章' : n + ' 章')
          .fontSize(15).layoutWeight(1).fontColor(r.p.primary)
          .backgroundColor(r.p.selected).height(45).onClick(() => this.timer(0, n))
      }, (n: number) => String(n))
    }.width('100%').margin({ top: 8 })
    navRow({ icon: $r('app.media.ic_format_list_numbered'),
      name: this.state.singleTrack ? '自定义音频条数' : '自定义章节数',
      detail: this.state.singleTrack ? '1 至 99 条' : '1 至 99 章',
      tap: () => { this.numberOfChapters = '3'; this.timerPrompt = 'chapters'; } })
    Divider().color(r.p.hairline).margin({ top: 12, bottom: 8 })
    sleepSetting()
  }

  @Builder
  skipRow($$: SkipRowArgs) {
    Row() {
      Text($$.name + '  ' + $$.value + ' 秒').fontColor(r.p.ink).fontSize(17).fontWeight(600).layoutWeight(1)
      action({ icon: $r('app.media.ic_remove'), label: $$.name + '减一秒', color: $$.value ? r.p.primary : r.p.muted,
        tap: () => $$.change(Math.max(0, $$.value - 1)) })
      action({ icon: $r('app.media.ic_add'), label: $$.name + '加一秒', color: $$.value < 180 ? r.p.primary : r.p.muted,
        tap: () => $$.change(Math.min(180, $$.value + 1)) })
    }.width('100%').margin({ top: 10 })
    Slider({ value: $$.value, min: 0, max: 180, step: 1 }).selectedColor(r.p.primary).blockColor(r.p.primary)
      .onChange((v: number) => $$.change(Math.round(v))).accessibilityText($$.name)
    if ($$.sample > 0 && $$.sample <= 180) {
      link({ label: ($$.name === '片头' ? '用当前进度设片头' : '用剩余时间设片尾') + ' · ' + $$.sample + ' 秒',
        tap: () => $$.change($$.sample) })
    }
  }

  @Builder
  skip() {
    Column() {
      caption({ text: '仅此专辑 · ' + (this.state.book?.title ?? ''), color: r.p.muted })
      caption({ text: this.issue || '片头片尾设置随账号同步。', color: this.issue ? r.p.orange : r.p.muted })
      if (this.duration > 0) {
        Row().height(8)
        caption({ text: '当前章  ' + clock(this.elapsed) + ' / ' + clock(this.duration), color: r.p.primary })
      }
      this.skipRow({ name: '片头', value: this.intro, sample: Math.floor(this.elapsed / 1000),
        change: (n: number) => { this.edited = true; this.intro = n; } })
      this.skipRow({ name: '片尾', value: this.outro, sample: Math.ceil((this.duration - this.elapsed) / 1000),
        change: (n: number) => { this.edited = true; this.outro = n; } })
      if (this.duration && (this.intro + this.outro) * 1000 >= this.duration) {
        caption({ text: '当前章较短，将完整播放。', color: r.p.orange })
      }
      Row({ space: 8 }) {
        link({ label: '重置', tap: () => { this.edited = true; this.intro = 0; this.outro = 0; } })
        Blank()
        pill({ text: this.saving ? '保存中…' : '保存到本专辑', icon: $r('app.media.ic_check'), p: r.p, tap: () => this.saveSkip() })
      }.width('100%').margin({ top: 14 })
    }.width('100%').alignItems(HorizontalAlign.Start).enabled(!this.saving)
  }

  @Builder
  more($$: MoreArgs) {
    navRow({ icon: $r('app.media.ic_history'), name: '本书收听明细', tap: () => r.go('activity', $$.book.item_id, $$.book.title) })
    if (!this.state.error && this.state.message !== '已听完') {
      navRow({ icon: this.state.repeatA >= 0 ? $r('app.media.ic_repeat_filled') : $r('app.media.ic_repeat'),
        name: '片段复听', tap: () => { r.panel = 'repeat'; }, detail: this.state.repeatA >= 0 ? '已开启' : '' })
    }
    navRow({ icon: $r('app.media.ic_skip_next'), name: '跳过片头片尾', tap: () => { r.panel = 'skip'; } })
    navRow({ icon: $r('app.media.ic_subtitles'), name: '字幕跟读', tap: () => r.go('captions', $$.book.item_id, $$.book.title) })
    navRow({ icon: $r('app.media.ic_graphic_eq'), name: '切换播放来源', tap: () => { r.panel = 'source'; },
      detail: this.state.mode === 'offline' ? '本机副本' : this.state.mode === 'direct' ? '原音直放' : this.state.mode === 'remux' ? '重封装' : 'HLS' })
    Divider().color(r.p.hairline)
    if (r.profile?.site.collection_tracks) {
      navRow({ icon: $r('app.media.ic_playlist_add'), name: '加入书单', tap: () => {
        const current = r.player?.snapshot;
        const timeline = r.player?.clock;
        if (!current?.book || current.loading || !timeline || current.book.item_id !== $$.book.item_id ||
          current.book.media_version_id !== $$.book.media_version_id ||
          timeline.data.media_version_id !== $$.book.media_version_id) {
          r.message('当前音频不可用，请重试');
          return;
        }
        const track = current.singleTrack ? current.chapter?.chapter_id : timeline.track(current.position).track_id;
        if (!track || !timeline.data.tracks.some(t => t.track_id === track)) {
          r.message('当前音频不可用，请重试');
          return;
        }
        r.bookPanel({ item_id: current.book.item_id, title: current.book.title, cover: current.book.cover,
          media_version_id: timeline.data.media_version_id, timeline: timeline.data }, 'listPicker', track);
      }, detail: '仅加入当前单集' })
    }
    if (r.local($$.book.item_id)) {
      navRow({ icon: $r('app.media.ic_offline_pin'), name: '管理本机副本', tap: () => r.go('downloads') })
    } else if (r.allowed($$.book)) {
      navRow({ icon: $r('app.media.ic_download'), name: '下载整书', tap: () => r.download($$.book) })
    }
    navRow({ icon: $r('app.media.ic_feedback'), name: '反馈播放问题', tap: () => r.go('feedback', $$.book.item_id, $$.book.title) })
    Divider().color(r.p.hairline)
    switchRow({ title: '睡前模式', checked: r.prefs.bedtime, toggle: (v: boolean) => r.settings(p => { p.bedtime = v; }) })
    navRow({ icon: $r('app.media.ic_settings'), name: '播放设置', tap: () => r.go('settings', 'playback') })
  }

  @Builder
  bookmarks($$: BookmarksArgs) {
    Row({ space: 9 }) {
      Button('加书签 · ' + clock(this.state.position)).layoutWeight(1).height(47).fontSize(15)
        .backgroundColor(r.p.primary).fontColor(r.p.onPrimary).onClick(() => {
          if (r.player?.clock) {
            r.mark($$.book, r.player.clock.point(this.state.position));
            r.run(() => r.saveMark(''));
          }
        })
      pill({ text: '写笔记', icon: $r('app.media.ic_edit_note'), p: r.p, tap: () => {
        if (r.player?.clock) r.mark($$.book, r.player.clock.point(this.state.position));
      } })
    }.width('100%').padding({ top: 8, bottom: 12 })
    if (this.issue) { failure({ message: this.issue, retry: () => this.readMarks() }) }
    else if (this.fetching) { loading({}) }
    else if (!this.marks.length) { hint({ title: '还没有书签', message: '听到想留的段落，在播放器中添加书签。' }) }
    ForEach(this.marks, (mark: Bookmark) => {
      Row() {
        Column({ space: 5 }) {
          Text(mark.note || r.player?.clock?.chapter(mark.position.book_ms).title).fontSize(16).fontColor(r.p.ink)
          caption({ text: clock(mark.position.book_ms), color: r.p.muted })
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
          .onClick(() => {
            if (mark.position.media_version_id !== $$.book.media_version_id) r.message('这枚书签属于旧版音频');
            else { r.player?.seek(mark.position.book_ms); r.panel = ''; }
          })
        action({ icon: $r('app.media.ic_edit'), label: '编辑书签', color: r.p.ink, tap: () => r.mark($$.book, mark.position, mark) })
      }.width('100%').padding({ top: 9, bottom: 9 })
    }, (mark: Bookmark) => mark.bookmark_id)
  }

  build() {
    if (this.panel === 'sound') {
      SoundPanel()
    } else if (this.panel === 'chapters' && this.state.queueSize) {
      ReaderSheet({ title: this.state.queueTitle, scroll: false }) {
        QueueDirectory({ current: this.state.queueIndex, order: r.player?.orderVersion ?? 0 }).width('100%').height(r.height * 0.68)
          .padding({ left: 19, right: 19, bottom: r.bottom + 12 })
      }
    } else if (this.panel === 'chapters' && this.state.book && r.player?.clock) {
      ReaderSheet({ title: '目录', scroll: false }) {
        Column() {
          Chapters({ book: this.state.book!, time: r.player!.clock!, at: this.state.position, inPlayer: true,
            marks: this.marks })
        }.width('100%').height(r.height * 0.68).padding({ left: 19, right: 19, bottom: r.bottom + 12 })
      }
    } else if (this.panel === 'timer' && this.timerPrompt) {
      this.timerEntry()
    } else {
      ReaderSheet({ title: panels[this.panel], startSignal: this.timerStart }) {
        if (this.panel === 'speed') { SpeedOptions({ current: true }) }
        else if (this.panel === 'source') { playbackChoices(true) }
        else if (this.panel === 'timer') { this.sleep() }
        else if (this.panel === 'skip') { this.skip() }
        else if (this.panel === 'repeat') { Practice({ state: this.state }) }
        else if (this.panel === 'more' && this.state.book) { this.more({ book: this.state.book! }) }
        else if (this.panel === 'bookmarks' && this.state.book) { this.bookmarks({ book: this.state.book! }) }
      }
    }
  }
}
