const cardStore = new LocalStorage();

@Entry(cardStore)
@Component
struct ReaderCard {
  @LocalStorageProp('formId') formId: string = '';
  @LocalStorageProp('wide') wide: boolean = false;
  @LocalStorageProp('title') title: string = 'Audnext';
  @LocalStorageProp('detail') detail: string = '打开播放器';
  @LocalStorageProp('playing') playing: boolean = false;
  @LocalStorageProp('active') active: boolean = false;
  @LocalStorageProp('canMark') canMark: boolean = false;
  @LocalStorageProp('progress') progress: number = 0;
  @LocalStorageProp('ticket') ticket: string = '';
  @LocalStorageProp('imageName') imageName: string = '';
  @LocalStorageProp('dark') dark: boolean = false;
  @LocalStorageProp('accent') accent: string = '#00695C';

  private open(resume: boolean): void {
    postCardAction(this, {
      action: 'router', abilityName: 'EntryAbility',
      params: { readerCard: resume && this.ticket ? 'resume' : 'open', ticket: this.ticket, formId: this.formId }
    });
  }

  private command(action: string): void {
    if (!this.active || !this.ticket) {
      this.open(action === 'play');
      return;
    }
    postCardAction(this, {
      action: 'call', abilityName: 'EntryAbility',
      params: { method: 'controlReader', command: action, ticket: this.ticket, formId: this.formId }
    });
  }

  @Builder
  control(icon: Resource, label: string, action: string) {
    Button({ type: ButtonType.Circle }) {
      Image(icon).width(21).height(21).fillColor(this.dark ? '#DCF2EA' : '#223E37')
    }.width(38).height(38).padding(0).backgroundColor(Color.Transparent)
      .accessibilityText(label).onClick(() => this.command(action))
  }

  build() {
    Column() {
      Row({ space: 11 }) {
        Image(this.imageName ? 'memory://' + this.imageName : $r('app.media.brand'))
          .width(this.wide ? 64 : 40).height(this.wide ? 64 : 40).borderRadius(this.wide ? 14 : 10)
          .objectFit(this.imageName ? ImageFit.Cover : ImageFit.Contain)
        Column({ space: 4 }) {
          Text(this.title).fontColor(this.dark ? '#EDF8F5' : '#162D28').fontWeight(600)
            .fontSize(this.wide ? 17 : 15).maxLines(this.wide ? 2 : 1).textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.detail).fontSize(this.wide ? 14 : 12).fontColor(this.dark ? '#B2CDC3' : '#536C62')
            .maxLines(this.wide ? 1 : 2).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      }.width('100%').layoutWeight(1).accessibilityGroup(true).onClick(() => this.open(false))
      if (this.progress > 0) {
        Progress({ value: this.progress, total: 100 }).color(this.accent)
          .backgroundColor(this.dark ? '#34504A' : '#D6E8E1').width('100%').margin({ top: 5, bottom: 7 })
      }
      Row() {
        if (this.wide) {
          if (this.imageName) {
            Image($r('app.media.brand')).width(28).height(28).onClick(() => this.open(false))
          } else {
            Text('Audnext').fontColor(this.accent).fontSize(14).fontWeight(600).onClick(() => this.open(false))
          }
          Blank()
        }
        if (this.wide && this.active) {
          this.control($r('app.media.ic_fast_rewind'), '快退', 'back')
        }
        Button({ type: ButtonType.Circle }) {
          Image(this.playing ? $r('app.media.ic_pause') : $r('app.media.ic_play_arrow')).width(23).height(23)
            .fillColor(this.dark ? '#0C322A' : '#FFFFFF')
        }.width(42).height(42).backgroundColor(this.accent).padding(0).margin({ left: 6, right: 6 })
          .accessibilityText(this.playing ? '暂停' : '继续收听')
          .onClick(() => this.command(this.playing ? 'pause' : 'play'))
        if (this.wide && this.active) {
          this.control($r('app.media.ic_fast_forward'), '快进', 'forward')
        }
        if (this.canMark) {
          this.control($r('app.media.ic_bookmark_add'), '添加书签', 'mark')
        }
      }.justifyContent(FlexAlign.Center).width('100%').height(46)
    }.width('100%').height('100%').padding({ left: this.wide ? 17 : 12, right: this.wide ? 17 : 12,
      top: 10, bottom: 9 }).linearGradient({ angle: 150, colors: [
        [this.dark ? '#19342F' : '#F6FCFB', 0], [this.dark ? '#11221F' : '#DDEFE6', 1]
      ] })
  }
}
