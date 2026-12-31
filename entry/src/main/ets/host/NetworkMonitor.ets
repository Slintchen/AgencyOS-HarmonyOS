import { connection } from '@kit.NetworkKit';

function defaultNetId(): number | undefined {
  try {
    return connection.getDefaultNetSync().netId;
  } catch {
    // Unknown is not offline: the first event should establish the baseline.
    return undefined;
  }
}

function unsubscribe(listener: connection.NetConnection): void {
  try {
    listener.unregister(() => {});
  } catch {
    // The listener is already detached from the host even if the service is down.
  }
}

export class NetworkMonitor {
  private listener: connection.NetConnection | undefined = undefined;
  private registered: boolean = false;

  start(restored: () => void): void {
    this.close();
    try {
      const listener = connection.createNetConnection();
      this.listener = listener;
      let current = defaultNetId();
      listener.on('netLost', (net: connection.NetHandle) => {
        // A late loss of the previous network must not clear its replacement.
        if (this.listener === listener && (current === undefined || current === net.netId)) {
          current = 0;
        }
      });
      listener.on('netUnavailable', () => {
        if (this.listener === listener) {
          current = 0;
        }
      });
      listener.on('netAvailable', (net: connection.NetHandle) => {
        if (this.listener !== listener || net.netId <= 0 || current === net.netId) {
          return;
        }
        const notify = current !== undefined;
        current = net.netId;
        if (notify) {
          restored();
        }
      });
      listener.register((error) => {
        if (this.listener !== listener) {
          // close() may have run while the service was registering this listener.
          if (!error) {
            unsubscribe(listener);
          }
          return;
        }
        if (error) {
          this.listener = undefined;
          return;
        }
        this.registered = true;
      });
    } catch {
      // Network notifications are optional; leave the host free to retry later.
      this.close();
    }
  }

  close(): void {
    const listener = this.listener;
    this.listener = undefined;
    if (listener && this.registered) {
      this.registered = false;
      unsubscribe(listener);
    }
  }
}
