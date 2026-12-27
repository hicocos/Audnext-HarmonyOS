import { taskpool } from '@kit.ArkTS';
import { NowPlaying } from '../core/Player';
import { allowsShift, cuePosition, lineAt, subtitleKey, TimedText, Cue } from '../core/TimedText';
import { clock } from '../core/Timeline';
import { explain } from '../core/Site';
import { openTimedText, parseDocument } from '../platform/Documents';
import { Books } from '../model/Books';
import { r, Route } from '../model/Reader';
import { IndexSource } from './Chapters';
import { action, caption, glyph, pill } from './Theme';
import { backTitle, header, hint, link, loading, navRow, ReadingEdges, section, Segments, switchRow } from './Common';
import { ConfirmSheet, option, ReaderSheet } from './Drawer';

@ComponentV2
export struct CaptionsPage {
  @Param @Require state: NowPlaying;
  @Param @Require data: Books;
  @Param @Require route: Route;
  @Local document?: TimedText;
  @Local proposed?: TimedText;
  @Local issue: string = '';
  @Local single: boolean = false;
  @Local current: number = -1;
  @Local trackNumber: number = 1;
  @Local searching: boolean = false;
  @Local query: string = '';
  @Local following: boolean = true;
  @Local busy: boolean = false;
  @Local count: number = 0;
  @Local firstVisible: number = 0;
  @Local lastVisible: number = -1;
  @Local selected: number = -1;
  @Local delayMs: number = 0;
  @Local font: number = 21;
  private scope: string = '';
  private bookId: string = '';
  private focusAt: number = 0;
  private source = new IndexSource();
  private scroller = new Scroller();
  private followTimer = -1;
  private alive = false;

  aboutToAppear(): void {
    this.alive = true;
    this.update();
    r.awake(r.prefs.awake);
  }

  aboutToDisappear(): void {
    this.alive = false;
    clearTimeout(this.followTimer);
    r.awake(false);
  }

  @Monitor('data.subtitleLines')
  cleared(): void {
    if (this.data.subtitleLines === 0) {
      this.document = undefined;
      this.scope = '';
      this.update();
    }
  }

  @Monitor('state')
  update(): void {
    const book = this.state.book;
    const time = r.player?.clock;
    if (!book || !time || !this.alive || this.data !== r.books) return;
    const id = subtitleKey(book);
    const track = time.track(this.state.position);
    if (id !== this.bookId) {
      this.bookId = id;
      this.single = r.db!.read<boolean>(r.client!.owner, 'subtitleMode', id) ?? false;
    }
    const key = this.single ? subtitleKey(book, track) : id;
    if (this.scope !== key) {
      this.trackNumber = track.ordinal || time.data.tracks.indexOf(track) + 1;
      this.scope = key;
      this.issue = '';
      this.proposed = undefined;
      this.searching = false;
      this.following = true;
      this.selected = -1;
      if (['sentence', 'tuneText', 'removeText'].includes(r.panel)) r.panel = '';
      try {
        this.document = this.data.subtitles.load(key);
      } catch (e) {
        this.document = undefined;
        this.issue = explain(e as Error);
      }
      this.filter('');
      this.locate(false);
    }
    const index = this.document ? lineAt(this.document, this.state.position) : -1;
    if (index !== this.current) {
      this.current = index;
      if (this.following && !this.searching && !this.proposed) this.locate(true);
    }
  }

  private switchTo(single: boolean): void {
    this.single = single;
    r.db!.write(r.client!.owner, 'subtitleMode', this.bookId, single);
    r.panel = '';
    this.scope = '';
    this.update();
  }

  private async importText(): Promise<void> {
    if (!r.context || this.busy || !r.player?.clock) return;
    const key = this.scope;
    const time = r.player.clock;
    const track = time.track(this.state.position);
    const duration = this.single ? track.duration_ms : time.data.duration_ms;
    const offset = this.single ? track.offset_ms : 0;
    r.panel = '';
    this.issue = '';
    this.busy = true;
    try {
      const file = await openTimedText(r.context);
      if (!file || !this.alive || r.books !== this.data) return;
      const parsed = await taskpool.execute(parseDocument, file.text, file.name, duration, offset) as TimedText;
      if (!this.alive || r.books !== this.data) return;
      if (key !== this.scope) throw new Error('播放内容已经切换，请为当前音频重新选择字幕');
      this.proposed = parsed;
      this.searching = false;
    } catch (e) { this.issue = explain(e as Error); }
    finally { this.busy = false; }
  }

  private accept(): void {
    if (!this.proposed) return;
    try {
      this.data.subtitles.save(this.scope, this.proposed);
      this.data.subtitleLines = this.data.subtitles.total();
      this.document = this.proposed;
      this.proposed = undefined;
      this.current = lineAt(this.document, this.state.position);
      this.following = true;
      this.filter('');
      this.locate(false);
    } catch (e) { r.message(explain(e as Error)); }
  }

  private filter(query: string): void {
    this.query = query;
    const text = query.toLowerCase().trim();
    const rows: number[] = [];
    if (this.document) {
      for (let i = 0; i < this.document.cues.length; i++) {
        if (!text || this.document.cues[i].text.toLowerCase().includes(text)) rows.push(i);
      }
    }
    this.count = rows.length;
    this.source.reset(rows);
    if (this.searching && rows.length) this.scroller.scrollToIndex(0, false, ScrollAlign.START);
  }

  private locate(animate: boolean): void {
    if (!this.document || !this.alive || this.searching) return;
    clearTimeout(this.followTimer);
    this.followTimer = setTimeout(() => {
      if (!this.alive || !this.document || !this.following || this.searching || this.proposed || this.busy) return;
      this.scroller.scrollToIndex(Math.max(0, this.current), animate && r.p.move, ScrollAlign.CENTER);
    }, animate ? 15 : 70);
  }

  private search(enable: boolean): void {
    this.searching = enable;
    this.following = !enable;
    this.filter('');
    if (!enable) this.locate(false);
  }

  private seek(index: number, repeat: boolean = false): void {
    const text = this.document;
    const player = r.player;
    if (!text || !text.cues[index] || !player) return;
    r.panel = '';
    if (this.searching) this.search(false);
    this.following = true;
    const start = cuePosition(text, index);
    const stop = cuePosition(text, index, true);
    if (repeat && stop - start < 500) {
      r.message('这句话不足半秒，请选择更长的片段');
      return;
    }
    if (repeat) player.repeat(start, stop, 3);
    else if (this.state.repeatB > 0) player.repeat();
    player.seek(start);
    player.play();
  }

  private bookmark(index: number, quick: boolean = false): void {
    const time = r.player?.clock;
    const book = this.state.book;
    if (!book || !time) return;
    const at = index >= 0 && this.document ? cuePosition(this.document, index) : this.state.position;
    r.mark(book, time.point(at));
    if (quick) r.run(() => r.saveMark(''));
  }

  private tune(): void {
    if (!this.document) return;
    this.delayMs = this.document.shift;
    this.font = r.prefs.captionSize;
    r.panel = 'tuneText';
  }

  private alignText(delay: number): void {
    if (!this.document) return;
    try {
      this.document = this.data.subtitles.shift(this.scope, this.document, delay);
      this.current = lineAt(this.document, this.state.position);
      r.panel = '';
      this.search(false);
    } catch (e) { r.message(explain(e as Error)); }
  }

  @Builder
  empty() {
    Column({ space: 13 }) {
      glyph({ icon: $r('app.media.ic_subtitles'), color: r.p.primary, size: 45 })
      Text('边听边读').fontSize(24).fontWeight(700).fontColor(r.p.ink)
      caption({ text: '支持 SRT、VTT 和 LRC，文件不超过 4 MB。', color: r.p.muted })
      Segments({ labels: ['整本书', '当前音轨'], index: this.single ? 1 : 0,
        choose: (i: number) => this.switchTo(i === 1) })
      caption({ text: this.single ? '从第 ' + this.trackNumber + ' 轨开头计时。' : '从全书起点计时。', color: r.p.muted })
      pill({ text: '选择本机字幕', icon: $r('app.media.ic_file_open'), p: r.p, tap: () => this.importText() })
      caption({ text: '字幕副本只保存在这台设备，不上传到站点。', color: r.p.muted, size: 13 })
    }.padding(18).width('100%').constraintSize({ maxWidth: 450 })
  }

  @Builder
  review(text: TimedText) {
    Column({ space: 12 }) {
      Text(text.name).fontSize(19).fontWeight(600).fontColor(r.p.ink).maxLines(2)
      caption({ text: text.cues.length + ' 条 · ' + (this.single ? '从当前音轨起点计时' : '从全书起点计时'), color: r.p.muted })
      Column({ space: 9 }) {
        ForEach(text.cues.slice(0, 4), (cue: Cue, i: number) => {
          Text(clock(cue.start - text.origin) + '　' + cue.text).maxLines(3)
            .fontSize(15).lineHeight(22).fontColor(r.p.ink)
        }, (cue: Cue) => String(cue.start) + '/' + cue.text)
      }.padding(15).backgroundColor(r.p.card).borderRadius(19).width('100%').alignItems(HorizontalAlign.Start)
      if (this.document) { caption({ text: '将替换字幕副本，保留原文件。', color: r.p.orange }) }
      Button('使用这份字幕').width('100%').height(47).backgroundColor(r.p.primary).fontColor(r.p.onPrimary)
        .onClick(() => this.accept())
      link({ label: '取消', tap: () => { this.proposed = undefined; this.locate(false); } })
    }.padding(19).width('100%').constraintSize({ maxWidth: 520 })
  }

  @Builder
  cue(index: number) {
    Column({ space: 5 }) {
      if (this.searching && this.document) {
        caption({ text: clock(cuePosition(this.document, index)), color: r.p.muted, size: 13 })
      }
      Text(this.document?.cues[index]?.text ?? '').width('100%')
        .fontColor(index === this.current ? r.p.primary : r.p.muted)
        .fontWeight(index === this.current ? 700 : 400).fontSize(r.prefs.captionSize)
        .lineHeight(r.prefs.captionSize * 1.55)
    }.width('100%').alignItems(HorizontalAlign.Start).borderRadius(17)
      .padding({ left: 13, right: 13, top: 12, bottom: 12 })
      .backgroundColor(index === this.current ? r.p.selected : Color.Transparent)
      .accessibilityGroup(true).accessibilityDescription(index === this.current ? '当前句' : '跳到这句话')
      .gesture(GestureGroup(GestureMode.Exclusive,
        LongPressGesture().onAction(() => {
          this.selected = index;
          this.focusAt = this.state.position;
          r.panel = 'sentence';
        }),
        TapGesture().onAction(() => this.seek(index))
      ))
  }

  @Builder
  sentences() {
    Column() {
      if (this.searching && this.query && this.count) {
        caption({ text: '找到 ' + this.count + ' 句 · 点句子开始收听', color: r.p.muted })
      }
      Stack({ alignContent: Alignment.Bottom }) {
        List({ scroller: this.scroller, space: 4 }) {
          if (!this.count) { ListItem() { hint({ title: '没有匹配的字幕', icon: $r('app.media.ic_search_off') }) } }
          LazyForEach(this.source, (index: number) => {
            ListItem() { this.cue(index) }
          }, (index: number) => this.scope + '/' + index)
          ListItem() { Row().height(64) }
        }.width('100%').height('100%').cachedCount(6).scrollBar(BarState.Off)
          .onScrollIndex((first: number, last: number) => {
            this.firstVisible = first;
            this.lastVisible = last;
          })
          .onTouch((event: TouchEvent) => {
            if (event.type === TouchType.Move && !this.searching) this.following = false;
          })
        if (r.p.move && !r.prefs.solid && this.count) {
          ReadingEdges({ above: this.firstVisible > 0, below: this.lastVisible >= 0 && this.lastVisible < this.count })
        }
        if (!this.searching && !this.following) {
          pill({ text: '回到当前句', icon: $r('app.media.ic_my_location'), p: r.p,
            tap: () => { this.following = true; this.locate(true); } })
        }
      }.width('100%').layoutWeight(1)
    }.width('100%').layoutWeight(1).padding({ left: 11, right: 11 })
  }

  @Builder
  bar() {
    Row() {
      backTitle({ title: this.state.book?.title ?? '字幕跟读' })
      if (this.document && !this.proposed) {
        action({ icon: this.searching ? $r('app.media.ic_close') : $r('app.media.ic_search'),
          label: this.searching ? '结束搜索' : '搜索字幕', color: r.p.ink, tap: () => this.search(!this.searching) })
        action({ icon: $r('app.media.ic_tune'), label: '调整字幕', color: r.p.ink, tap: () => this.tune() })
      }
      if (!this.proposed) {
        action({ icon: $r('app.media.ic_more_vert'), label: '字幕选项', color: r.p.ink,
          tap: () => { r.panel = 'textOptions'; } })
      }
    }.width('100%').padding({ left: 6, right: 7 })
    if (this.searching && this.document && !this.proposed) {
      Search({ value: this.query, placeholder: '查找句子' }).height(47).width('91%').backgroundColor(r.p.card)
        .fontColor(r.p.ink).placeholderColor(r.p.muted).onChange((v: string) => this.filter(v.slice(0, 100)))
    } else {
      Row() {
        Text(this.state.chapter?.title || clock(this.state.position) + ' / ' + clock(this.state.duration))
          .fontColor(r.p.muted).fontSize(14).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
        if (!this.proposed) {
          Row() {
            Text(this.single ? '第 ' + this.trackNumber + ' 轨' : '整书字幕').fontSize(14).fontColor(r.p.primary)
            glyph({ icon: $r('app.media.ic_expand_more'), color: r.p.primary, size: 17 })
          }.height(42).accessibilityGroup(true).onClick(() => { r.panel = 'textOptions'; })
        }
      }.width('100%').padding({ left: 19, right: 19 })
    }
  }

  @Builder
  transport() {
    if (this.state.repeatB > 0) {
      link({ label: '正在复听第 ' + this.state.repeatPass + ' 遍 · 结束复听', tap: () => r.player?.repeat() })
    }
    Row() {
      action({ icon: $r('app.media.ic_bookmark_add'), label: '在当前位置加书签', color: r.p.primary, tap: () => this.bookmark(-1) })
      action({ icon: $r('app.media.ic_skip_previous'), label: '上一句', color: this.current > 0 ? r.p.ink : r.p.hairline,
        tap: () => this.seek(this.current - 1), size: 27 })
      Button({ type: ButtonType.Circle }) {
        if (this.state.loading) {
          LoadingProgress().width(30).height(30).color(r.p.onPrimary)
        } else {
          glyph({ icon: this.state.playing ? $r('app.media.ic_pause') : $r('app.media.ic_play_arrow'), color: r.p.onPrimary, size: 30 })
        }
      }.width(57).height(57).backgroundColor(r.p.primary).padding(0)
        .accessibilityText(this.state.playing ? '暂停' : '播放').onClick(() => r.player?.toggle())
      action({ icon: $r('app.media.ic_skip_next'), label: '下一句',
        color: this.current + 1 < (this.document?.cues.length ?? 0) ? r.p.ink : r.p.hairline,
        tap: () => this.seek(this.current + 1), size: 27 })
      action({ icon: $r('app.media.ic_headphones'), label: '打开播放器', color: r.p.primary, tap: () => r.expand(false) })
    }.width('100%').height(82).justifyContent(FlexAlign.SpaceEvenly)
  }

  @Builder
  options() {
    ReaderSheet({ title: '字幕选项' }) {
      if (this.document) { caption({ text: this.document.name + ' · ' + this.document.cues.length + ' 条', color: r.p.muted }) }
      option({ text: '整书时间轴', selected: !this.single, choose: () => this.switchTo(false) })
      option({ text: '按音轨分开', detail: '每条音轨可以配不同字幕', selected: this.single, choose: () => this.switchTo(true) })
      navRow({ icon: $r('app.media.ic_file_open'), name: this.document ? '更换字幕' : '选择字幕', tap: () => this.importText() })
      switchRow({ title: '跟读时保持亮屏', checked: r.prefs.awake, toggle: (v: boolean) => {
        r.settings(p => { p.awake = v; });
        r.awake(v);
      } })
      if (this.document) {
        navRow({ icon: $r('app.media.ic_tune'), name: '时间校准与字号', tap: () => this.tune() })
        navRow({ icon: $r('app.media.ic_delete'), name: '移除当前字幕副本', tint: r.p.danger,
          tap: () => { r.panel = 'removeText'; } })
      }
    }
  }

  @Builder
  sentence() {
    ReaderSheet({ title: '句子操作' }) {
      Text(this.document?.cues[this.selected]?.text ?? '').fontSize(16).fontColor(r.p.ink)
        .maxLines(5).lineHeight(24).width('100%').margin({ bottom: 12 })
      navRow({ icon: $r('app.media.ic_play_arrow'), name: '从这句听', tap: () => this.seek(this.selected) })
      navRow({ icon: $r('app.media.ic_repeat'), name: '复听这句 3 遍', tap: () => this.seek(this.selected, true) })
      navRow({ icon: $r('app.media.ic_bookmark_add'), name: '在句首加书签', tap: () => this.bookmark(this.selected, true) })
      navRow({ icon: $r('app.media.ic_edit_note'), name: '在这里写笔记', tap: () => this.bookmark(this.selected) })
      navRow({ icon: $r('app.media.ic_sync'), name: '把这句对齐到 ' + clock(this.focusAt),
        tap: () => this.alignText(this.focusAt - this.document!.cues[this.selected].start) })
    }
  }

  @Builder
  calibration() {
    ReaderSheet({ title: '时间校准与字号' }) {
      section({ title: '字幕时间', label: '归零', more: () => { this.delayMs = 0; } })
      Row() {
        Button('提前 0.5 秒').height(43).fontColor(r.p.primary).fontSize(14).backgroundColor(r.p.selected)
          .padding({ left: 10, right: 10 }).onClick(() => { this.delayMs -= 500; })
        Text((this.delayMs > 0 ? '+' : '') + (this.delayMs / 1000).toFixed(2) + ' s')
          .fontColor(r.p.ink).fontSize(15).fontWeight(600).layoutWeight(1).textAlign(TextAlign.Center)
        Button('延后 0.5 秒').height(43).fontColor(r.p.primary).fontSize(14).backgroundColor(r.p.selected)
          .padding({ left: 10, right: 10 }).onClick(() => { this.delayMs += 500; })
      }.width('100%').margin({ bottom: 10 })
      caption({ text: '长按字幕可对齐到当前位置。', color: r.p.muted })
      section({ title: '字幕字号  ' + this.font })
      Slider({ min: 14, max: 34, value: this.font, step: 1 }).selectedColor(r.p.primary).blockColor(r.p.primary)
        .accessibilityText('字幕字号').onChange((v: number) => { this.font = Math.round(v); })
      Text('听到哪一句，就读到哪一句。').fontColor(r.p.primary).fontSize(this.font)
        .lineHeight(this.font * 1.55).margin({ top: 10, bottom: 14 })
      if (this.document && !allowsShift(this.document, this.delayMs)) {
        caption({ text: '此偏移量会让所有字幕都超出音频范围，请调整或归零。', color: r.p.danger })
      }
      Button('应用').height(47).width('100%').backgroundColor(r.p.primary).fontColor(r.p.onPrimary)
        .enabled(!!this.document && allowsShift(this.document!, this.delayMs)).onClick(() => {
          r.settings(p => { p.captionSize = this.font; });
          this.alignText(this.delayMs);
        })
    }
  }

  build() {
    Stack() {
      Column() {
        if (!this.state.book || !r.player?.clock) {
          header({ title: '字幕跟读' })
          if (this.state.loading) { loading({}) }
          else {
            hint({ title: '请先开始收听', message: this.state.error })
            link({ label: '返回', tap: () => r.back() })
          }
        } else {
          this.bar()
          if (this.issue) { caption({ text: this.issue, color: r.p.danger }) }
          if (this.busy || this.proposed || !this.document) {
            Scroll() {
              if (this.busy) { loading({ label: '正在处理字幕' }) }
              else if (this.proposed) { this.review(this.proposed) }
              else { this.empty() }
            }.width('100%').layoutWeight(1).scrollBar(BarState.Off)
          } else {
            this.sentences()
          }
          this.transport()
        }
      }.width('100%').height('100%').constraintSize({ maxWidth: 750 }).padding({ bottom: r.bottom })
      if (r.routes[r.routes.length - 1]?.key === this.route.key) {
        if (r.panel === 'textOptions') { this.options() }
        else if (r.panel === 'tuneText' && this.document) { this.calibration() }
        else if (r.panel === 'sentence' && this.document && this.selected >= 0) { this.sentence() }
        else if (r.panel === 'removeText') {
          ConfirmSheet({ title: '移除字幕', label: '移除', description: '保留原文件与音频。', confirm: () => {
            this.data.removeSubtitles(this.scope);
            this.scope = '';
            this.update();
            r.panel = '';
          } })
        }
      }
    }.width('100%').height('100%')
  }
}
