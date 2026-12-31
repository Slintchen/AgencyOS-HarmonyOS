import { AbilityConstant, UIAbility, Want } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { pairOrigin } from '../host/CompanionLink';

export default class EntryAbility extends UIAbility {
  onCreate(want: Want, _launchParam: AbilityConstant.LaunchParam): void {
    this.receiveLink(want);
  }

  onNewWant(want: Want, _launchParam: AbilityConstant.LaunchParam): void {
    this.receiveLink(want);
  }

  private receiveLink(want: Want): void {
    const raw = want.uri;
    if (raw && pairOrigin(raw, this.context.applicationInfo.debug) !== '') {
      AppStorage.setOrCreate('pairLink', raw);
    }
  }

  onWindowStageCreate(stage: window.WindowStage): void {
    stage.loadContent('pages/Index');
  }

  onForeground(): void {
    AppStorage.setOrCreate('active', true);
  }

  onBackground(): void {
    AppStorage.setOrCreate('active', false);
  }
}
