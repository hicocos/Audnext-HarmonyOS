import { ConfigurationConstant, UIAbility, Want } from '@kit.AbilityKit';
import { Configuration } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { systemShare } from '@kit.ShareKit';
import { parseBookLink } from '../core/Sharing';
import { rpc } from '@kit.IPCKit';
import { CardAction } from '../core/Cards';
import { r } from '../model/Reader';

class CardReply implements rpc.Parcelable {
  private accepted: boolean;

  constructor(accepted: boolean) {
    this.accepted = accepted;
  }

  marshalling(message: rpc.MessageSequence): boolean {
    message.writeBoolean(this.accepted);
    return true;
  }

  unmarshalling(message: rpc.MessageSequence): boolean {
    this.accepted = message.readBoolean();
    return true;
  }
}

export default class EntryAbility extends UIAbility {
  private launch?: Want;
  private ready: boolean = false;

  onCreate(want: Want): void {
    this.launch = want;
    try {
      this.callee.on('controlReader', (message: rpc.MessageSequence): rpc.Parcelable => {
        try {
          const raw = message.readString();
          if (this.ready && raw.length < 1024) {
            const action = JSON.parse(raw) as CardAction;
            if (action && action.command !== 'resume') return new CardReply(r.cardControl(action));
          }
        } catch {}
        return new CardReply(false);
      });
    } catch {}
  }

  async onWindowStageCreate(stage: window.WindowStage): Promise<void> {
    const win = await stage.getMainWindow();
    await r.boot(this.context, win);
    await stage.loadContent('pages/Index');
    this.ready = true;
    if (this.launch) this.receive(this.launch);
    this.launch = undefined;
  }

  onNewWant(want: Want): void {
    if (this.ready) this.receive(want);
    else this.launch = want;
  }

  private async receive(want: Want): Promise<void> {
    const card = want.parameters?.['readerCard'];
    if (card === 'resume') {
      const action: CardAction = { command: 'resume', ticket: String(want.parameters?.['ticket'] ?? ''),
        formId: String(want.parameters?.['formId'] ?? '') };
      if (r.cardControl(action)) return;
    }
    if (card === 'open' && r.audio.book) r.expand(false);
    if (want.parameters?.['player'] === true && r.audio.book) r.expand(false);
    if (want.action !== 'ohos.want.action.sendData' || !canIUse('SystemCapability.Collaboration.SystemShare')) return;
    const client = r.client;
    try {
      const records = (await systemShare.getSharedData(want)).getRecords();
      if (!this.ready || r.client !== client) return;
      if (records.length === 1 && ['general.plain-text', 'general.hyperlink'].includes(records[0].utd)) {
        const link = parseBookLink(records[0].content ?? '');
        if (link) {
          r.receive(link);
          return;
        }
      }
    } catch {}
    r.message('请分享 Audnext 书籍详情链接');
  }

  onConfigurationUpdate(config: Configuration): void {
    r.updateMode(config.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK);
  }

  onBackground(): void {
    r.background();
  }

  onForeground(): void {
    r.resume();
  }

  async onDestroy(): Promise<void> {
    this.ready = false;
    try { this.callee.off('controlReader'); } catch {}
    await r.shutdown();
  }
}
