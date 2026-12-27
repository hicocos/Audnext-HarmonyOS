import { ConfigurationConstant, UIAbility, Want } from '@kit.AbilityKit';
import { Configuration } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { r } from '../model/Reader';

export default class EntryAbility extends UIAbility {
  async onWindowStageCreate(stage: window.WindowStage): Promise<void> {
    const win = await stage.getMainWindow();
    await r.boot(this.context, win);
    await stage.loadContent('pages/Index');
  }

  onNewWant(want: Want): void {
    if (want.parameters?.['player'] === true && r.audio.book) r.expand(false);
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
    await r.shutdown();
  }
}
