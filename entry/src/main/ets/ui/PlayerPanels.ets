import { Book, Bookmark } from '../core/Models';
import { NowPlaying } from '../core/Player';
import { SkipSettings } from '../core/Playback';
import { ApiError, explain, safeId } from '../core/Site';
import { clock } from '../core/Timeline';
import { r } from '../model/Reader';
import { rates } from '../platform/HarmonyOutput';
import { randomId } from '../platform/Network';
import { action, caption, glyph, pill } from './Theme';
import { failure, hint, link, loading, navRow, section, Segments, switchRow } from './Common';
import { option, ReaderSheet } from './Drawer';
import { Chapters } from './Chapters';

interface SkipRowArgs {
  name: string;
  value: number;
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
        r.player?.open(r.audio.book.item_id, r.audio.position, r.audio.playing || !!r.audio.error, 'offline');
      }
    }, detail: '直接播放已校验的离线音频' })
  }
  ForEach(modes, (mode: string, i: number) => {
    option({ text: modeNames[i], selected: (!reopen || r.audio.mode !== 'offline') && r.prefs.playback === mode, choose: () => {
      r.settings(p => { p.playback = mode; });
      if (reopen && r.audio.book) {
        r.panel = '';
        r.player?.open(r.audio.book.item_id, r.audio.position, r.audio.playing || !!r.audio.error, 'online');
      }
    }, detail: modeNotes[i] })
  }, (mode: string) => mode)
}

@Builder
export function speedChoices() {
  Text(r.prefs.speed + '×').fontWeight(600).fontSize(33).fontColor(r.p.primary)
    .padding({ top: 5, bottom: 9 })
  Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Center }) {
    ForEach(rates(), (rate: number) => {
      Button(rate + '×').height(46).width('29%').fontSize(16).margin(5)
        .fontColor(rate === r.prefs.speed ? r.p.onPrimary : r.p.primary)
        .backgroundColor(rate === r.prefs.speed ? r.p.primary : r.p.selected)
        .onClick(() => r.settings(p => { p.speed = rate; }))
    }, (rate: number) => String(rate))
  }.width('100%')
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
  @Local marks: Bookmark[] = [];
  @Local issue: string = '';
  @Local fetching: boolean = false;
  @Local intro: number = 0;
  @Local outro: number = 0;
  @Local revision: number = 0;
  @Local saving: boolean = false;
  @Local volume: number = r.prefs.volume;

  aboutToAppear(): void {
    this.prepare();
  }

  @Monitor('panel')
  prepare(): void {
    this.issue = '';
    if (this.panel === 'skip') this.readSkip();
    if (this.panel === 'bookmarks' || this.panel === 'chapters') this.readMarks();
  }

  private async readMarks(): Promise<void> {
    const book = this.state.book;
    if (!book || !r.books) return;
    this.fetching = true;
    try {
      this.marks = await r.books.marks(book);
    } catch (e) {
      this.issue = explain(e as Error);
    } finally {
      this.fetching = false;
    }
  }

  private async readSkip(): Promise<void> {
    const book = this.state.book;
    if (!book) return;
    this.issue = '';
    this.fetching = true;
    try {
      const settings = await r.client!.get<SkipSettings>('items/' + safeId(book.item_id) + '/skip-settings');
      if (settings.item_id !== book.item_id) throw new Error('站点返回的专辑设置不匹配');
      this.intro = settings.intro_seconds;
      this.outro = settings.outro_seconds;
      this.revision = settings.revision;
    } catch (e) {
      this.issue = explain(e as Error);
    } finally {
      this.fetching = false;
    }
  }

  private async saveSkip(): Promise<void> {
    if (!this.state.book || this.saving) return;
    this.saving = true;
    try {
      const change: SkipEdit = { intro_seconds: this.intro, outro_seconds: this.outro, expected_revision: this.revision };
      const settings = await r.client!.json<SkipSettings>('PUT',
        'items/' + safeId(this.state.book.item_id) + '/skip-settings', JSON.stringify(change), randomId());
      r.player?.updateSkip(settings);
      r.message('已保存本专辑设置');
      r.panel = '';
    } catch (e) {
      if (e instanceof ApiError && e.status === 409) this.readSkip();
      r.message(explain(e as Error));
    } finally {
      this.saving = false;
    }
  }

  private timer(minutes: number, chapters: number = 0): void {
    if (minutes) r.settings(p => { p.lastTimer = minutes; });
    r.player?.sleep(minutes, chapters);
    r.seconds = Math.round(minutes * 60);
    r.panel = '';
    r.message(minutes ? minutes + ' 分钟后暂停' : chapters ?
      (chapters === 1 ? '本章结束后暂停' : chapters + ' 章后暂停') : '已关闭定时');
  }

  @Builder
  sleep() {
    if (this.state.timerAt || this.state.timerEnd) {
      Row() {
        Text(this.state.timerAt ? '剩余 ' + clock(r.seconds * 1000) : '听至 ' + clock(this.state.timerEnd))
          .fontSize(18).fontColor(r.p.primary)
        Blank()
        link({ label: '关闭定时', tap: () => this.timer(0), color: r.p.danger })
      }.width('100%')
      if (this.state.timerAt) {
        switchRow({ title: '到时播完本章再停', checked: r.prefs.finishChapter,
          toggle: (v: boolean) => r.settings(p => { p.finishChapter = v; }) })
        Row({ space: 9 }) {
          ForEach([5, 10, 15], (m: number) => {
            Button('+ ' + m + ' 分钟').fontSize(14).layoutWeight(1).fontColor(r.p.primary)
              .backgroundColor(r.p.selected).onClick(() => {
                r.player?.extendTimer(m);
                r.seconds += m * 60;
              })
          }, (m: number) => String(m))
        }.width('100%')
      } else if (this.state.timerEnd < this.state.duration) {
        link({ label: '再听一章', tap: () => r.player?.extendTimer(0) })
      }
    }
    section({ title: '按时间' })
    Row({ space: 9 }) {
      ForEach([15, 30, 60], (m: number) => {
        Button(m + ' 分钟').fontSize(15).layoutWeight(1).fontColor(r.p.primary)
          .backgroundColor(r.p.selected).height(45).onClick(() => this.timer(m))
      }, (m: number) => String(m))
    }.width('100%')
    Row({ space: 9 }) {
      TextInput({ text: this.minutes, placeholder: '自定分钟数' }).fontSize(16).fontColor(r.p.ink).layoutWeight(1)
        .type(InputType.Number).maxLength(3).backgroundColor(r.p.light).height(46)
        .onChange((text: string) => { this.minutes = text; })
      Text('分钟').fontColor(r.p.muted).fontSize(14)
      pill({ text: '开始定时', icon: $r('app.media.ic_timer'), p: r.p, tap: () => {
        const minutes = Number(this.minutes);
        if (Number.isInteger(minutes) && minutes >= 1 && minutes <= 360) this.timer(minutes);
        else r.message('请输入 1 到 360 分钟');
      } })
    }.width('100%').margin({ top: 12 })
    fadeOptions()
    switchRow({ title: '睡前模式', checked: r.prefs.bedtime, toggle: (v: boolean) => r.settings(p => { p.bedtime = v; }) })
    section({ title: '按章节' })
    caption({ text: this.state.repeatA >= 0 ? '按章定时将结束片段复听。' : '含当前章', color: r.p.muted })
    Row({ space: 7 }) {
      ForEach([1, 2, 3, 5], (n: number) => {
        Button(n === 1 ? '本章' : n + ' 章').fontSize(15).layoutWeight(1).fontColor(r.p.primary)
          .backgroundColor(r.p.selected).height(45).onClick(() => this.timer(0, n))
      }, (n: number) => String(n))
    }.width('100%').margin({ top: 8 })
    Row({ space: 9 }) {
      TextInput({ text: this.numberOfChapters, placeholder: '自定章节数' }).fontSize(16).fontColor(r.p.ink).layoutWeight(1)
        .type(InputType.Number).maxLength(2).backgroundColor(r.p.light).height(46)
        .onChange((text: string) => { this.numberOfChapters = text; })
      Text('章').fontColor(r.p.muted).fontSize(14)
      pill({ text: '听完暂停', icon: $r('app.media.ic_bedtime'), p: r.p, tap: () => {
        const count = Number(this.numberOfChapters);
        if (Number.isInteger(count) && count >= 1 && count <= 99) this.timer(0, count);
        else r.message('请输入 1 到 99 章');
      } })
    }.width('100%').margin({ top: 12 })
  }

  @Builder
  clipOptions() {
    section({ title: '复听次数' })
    Segments({ labels: ['2 次', '3 次', '5 次', '10 次', '无限'], index: [2, 3, 5, 10, 0].indexOf(r.prefs.repeatCount),
      choose: (i: number) => {
        const count = [2, 3, 5, 10, 0][i];
        r.settings(p => { p.repeatCount = count; });
        if (this.state.repeatB >= 0) r.player?.repeat(this.state.repeatA, this.state.repeatB, count);
      } })
    Text('当前进度  ' + clock(this.state.position)).width('100%').fontColor(r.p.muted).fontSize(15)
      .margin({ top: 10, bottom: 12 })
    navRow({ icon: $r('app.media.ic_my_location'), name: '设为起点 A', tap: () => r.player?.repeat(this.state.position),
      detail: this.state.repeatA < 0 ? '未设置' : clock(this.state.repeatA) })
    navRow({ icon: $r('app.media.ic_repeat'), name: '设为终点 B', tap: () => {
      if (this.state.repeatA < 0) {
        r.message('请先设置起点');
        return;
      }
      try {
        r.player?.repeat(this.state.repeatA, this.state.position, r.prefs.repeatCount);
        r.player?.seek(this.state.repeatA);
        r.panel = '';
      } catch (e) { r.message(explain(e as Error)); }
    }, detail: this.state.repeatB < 0 ? '未设置' : clock(this.state.repeatB) })
    Row({ space: 8 }) {
      Button('复听前 30 秒').layoutWeight(1).height(47).backgroundColor(r.p.primary).fontColor(r.p.onPrimary)
        .enabled(this.state.position >= 500).onClick(() => {
          const a = Math.max(0, this.state.position - 30000);
          r.player?.repeat(a, this.state.position, r.prefs.repeatCount);
          r.player?.seek(a);
          r.player?.play();
          r.panel = '';
        })
      if (this.state.repeatA >= 0) {
        link({ label: '结束复听', tap: () => { r.player?.repeat(); r.panel = ''; } })
      }
    }.width('100%').margin({ top: 14 })
  }

  @Builder
  skipRow($$: SkipRowArgs) {
    Row() {
      Text($$.name).fontColor(r.p.ink).fontSize(16).fontWeight(600).layoutWeight(1)
      action({ icon: $r('app.media.ic_remove'), label: '减少一秒', color: r.p.primary, tap: () => $$.change(Math.max(0, $$.value - 1)) })
      Text($$.value + ' 秒').fontColor(r.p.primary).fontWeight(600).fontSize(16)
      action({ icon: $r('app.media.ic_add'), label: '增加一秒', color: r.p.primary, tap: () => $$.change(Math.min(180, $$.value + 1)) })
    }.width('100%')
    Slider({ value: $$.value, min: 0, max: 180, step: 1 }).selectedColor(r.p.primary).blockColor(r.p.primary)
      .onChange((v: number) => $$.change(Math.round(v))).accessibilityText($$.name)
  }

  @Builder
  skip() {
    if (this.fetching) { loading({}) }
    else if (this.issue) { failure({ message: this.issue, retry: () => this.readSkip() }) }
    else {
      caption({ text: this.state.book?.title ?? '', color: r.p.muted })
      this.skipRow({ name: '跳过片头', value: this.intro, change: (n: number) => { this.intro = n; } })
      this.skipRow({ name: '跳过片尾', value: this.outro, change: (n: number) => { this.outro = n; } })
      Row({ space: 8 }) {
        link({ label: '重置', tap: () => { this.intro = 0; this.outro = 0; } })
        Blank()
        pill({ text: '保存到本专辑', icon: $r('app.media.ic_check'), p: r.p, tap: () => this.saveSkip() })
      }.width('100%').margin({ top: 14 })
    }
  }

  @Builder
  sound() {
    switchRow({ title: '系统音效', checked: r.prefs.systemEffects, toggle: (v: boolean) => r.settings(p => { p.systemEffects = v; }),
      note: '关闭后使用原声播放' })
    section({ title: '播放音量' })
    Row() {
      Slider({ value: this.volume, min: 0, max: 100, step: 1 }).layoutWeight(1)
        .selectedColor(r.p.primary).blockColor(r.p.primary).accessibilityText('应用内音量')
        .onChange((value: number, mode: SliderChangeMode) => {
          this.volume = Math.round(value);
          if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) r.settings(p => { p.volume = this.volume; });
        })
      Text(this.volume + '%').fontColor(r.p.primary).fontSize(16).width(50)
    }
  }

  @Builder
  more($$: MoreArgs) {
    navRow({ icon: $r('app.media.ic_history'), name: '本书收听明细', tap: () => r.go('activity', $$.book.item_id, $$.book.title) })
    navRow({ icon: $r('app.media.ic_repeat'), name: '片段复听', tap: () => { r.panel = 'repeat'; }, detail: this.state.repeatA >= 0 ? '已开启' : '' })
    navRow({ icon: $r('app.media.ic_skip_next'), name: '跳过片头片尾', tap: () => { r.panel = 'skip'; } })
    navRow({ icon: $r('app.media.ic_subtitles'), name: '字幕跟读', tap: () => r.go('captions', $$.book.item_id, $$.book.title) })
    navRow({ icon: $r('app.media.ic_graphic_eq'), name: '切换播放来源', tap: () => { r.panel = 'source'; },
      detail: this.state.mode === 'offline' ? '本机副本' : this.state.mode === 'direct' ? '原音直放' : this.state.mode === 'remux' ? '重封装' : 'HLS' })
    Divider().color(r.p.hairline)
    if (r.profile?.site.collection_tracks) {
      navRow({ icon: $r('app.media.ic_playlist_add'), name: '加入书单', tap: () => {
        const track = r.player?.clock?.track(this.state.position);
        if (!track) return;
        r.bookPanel($$.book, 'listPicker', track.track_id);
      }, detail: '仅加入当前单集' })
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
    if (this.panel === 'chapters' && this.state.book && r.player?.clock) {
      ReaderSheet({ title: '目录', scroll: false }) {
        Column() {
          Chapters({ book: this.state.book!, time: r.player!.clock!, at: this.state.position, inPlayer: true,
            marks: this.marks })
        }.width('100%').height(r.height * 0.68).padding({ left: 19, right: 19, bottom: r.bottom + 12 })
      }
    } else {
      ReaderSheet({ title: panels[this.panel] }) {
        if (this.panel === 'speed') { speedChoices() }
        else if (this.panel === 'source') { playbackChoices(true) }
        else if (this.panel === 'timer') { this.sleep() }
        else if (this.panel === 'sound') { this.sound() }
        else if (this.panel === 'skip') { this.skip() }
        else if (this.panel === 'repeat') { this.clipOptions() }
        else if (this.panel === 'more' && this.state.book) { this.more({ book: this.state.book! }) }
        else if (this.panel === 'bookmarks' && this.state.book) { this.bookmarks({ book: this.state.book! }) }
      }
    }
  }
}

interface SkipEdit {
  intro_seconds: number;
  outro_seconds: number;
  expected_revision: number;
}
