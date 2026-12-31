import { common } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';

export class TableWindow {
  // A replacement page must not snapshot the old page's still-pending overrides.
  private static pending: Promise<void> = Promise.resolve();
  private context: common.UIAbilityContext;
  private active: boolean = true;
  private closed: boolean = false;
  private queued: boolean = false;
  private awake: boolean = false;
  private orientation: window.Orientation | undefined = undefined;
  private previousAwake: boolean | undefined = undefined;
  private previousOrientation: window.Orientation | undefined = undefined;

  constructor(context: common.UIAbilityContext) {
    this.context = context;
  }

  command(value: string): void {
    if (this.closed) {
      return;
    }
    switch (value) {
      case 'awake':
      case 'release':
        this.awake = value === 'awake';
        break;
      case 'portrait':
        this.orientation = window.Orientation.PORTRAIT;
        break;
      case 'landscape':
        this.orientation = window.Orientation.LANDSCAPE;
        break;
      case 'system':
        this.orientation = undefined;
        break;
      default:
        return;
    }
    this.schedule();
  }

  foreground(active: boolean): void {
    if (!this.closed) {
      this.active = active;
      this.schedule();
    }
  }

  close(): void {
    if (!this.closed) {
      this.closed = true;
      this.active = false;
      this.schedule();
    }
  }

  private schedule(): void {
    if (this.queued) {
      return;
    }
    this.queued = true;
    TableWindow.pending = TableWindow.pending.then((): Promise<void> => {
      // Changes during an await need another pass; earlier changes coalesce.
      this.queued = false;
      return this.apply();
    }).catch((): void => {
      // Never let one failed update block subsequent pages.
    });
  }

  private async apply(): Promise<void> {
    let main: window.Window;
    try {
      main = this.context.windowStage.getMainWindowSync();
    } catch {
      // The window stage may already be gone during page teardown.
      return;
    }
    try {
      if (this.active && this.awake) {
        const current = main.getWindowProperties().isKeepScreenOn;
        if (this.previousAwake === undefined) {
          this.previousAwake = current;
        }
        if (!current) {
          await main.setWindowKeepScreenOn(true);
        }
      } else if (this.previousAwake !== undefined) {
        await main.setWindowKeepScreenOn(this.previousAwake);
        this.previousAwake = undefined;
      }
    } catch {
      // Keep the saved value for a later retry; orientation is independent.
    }
    try {
      if (this.active && this.orientation !== undefined) {
        const current = main.getPreferredOrientation();
        if (this.previousOrientation === undefined) {
          this.previousOrientation = current;
        }
        if (current !== this.orientation) {
          await main.setPreferredOrientation(this.orientation);
        }
      } else if (this.previousOrientation !== undefined) {
        await main.setPreferredOrientation(this.previousOrientation);
        this.previousOrientation = undefined;
      }
    } catch {
      // Some window modes do not permit an orientation change.
    }
  }
}
