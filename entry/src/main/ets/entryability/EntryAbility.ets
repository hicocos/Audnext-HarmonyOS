import { ConfigurationConstant, UIAbility, Want } from '@kit.AbilityKit';
import { Configuration } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { systemShare } from '@kit.ShareKit';
import { parseBookLink } from '../core/Sharing';
import { r } from '../model/Reader';

export default class EntryAbility extends UIAbility {
  private launch?: Want;
  private ready: boolean = false;

  onCreate(want: Want): void {
    this.launch = want;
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
    await r.shutdown();
  }
}
