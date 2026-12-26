import { UIAbility, Want } from '@kit.AbilityKit';
import { Tray } from '../model/Tray';

// STARTUP_HIDE has no onForeground. Do not create content or await the launch here.
export default class TrayAbility extends UIAbility {
  onCreate(want: Want): void {
    Tray.bind(this.context, want);
  }

  onNewWant(want: Want): void {
    Tray.bind(this.context, want);
  }

  onDestroy(): void {
    Tray.unbind(this.context);
  }
}
