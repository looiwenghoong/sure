import { Controller } from "@hotwired/stimulus";

// Closes the Telegram Mini App this page runs in. Uses Telegram's web_app_close
// event directly (https://core.telegram.org/api/web-events) because the
// telegram.org SDK script isn't allowed by the CSP. Outside Telegram it does
// nothing and the page stays as a fallback.
export default class extends Controller {
  static values = { auto: Boolean };

  connect() {
    if (this.autoValue) this.close();
  }

  close(event) {
    const proxy = window.TelegramWebviewProxy;
    if (!proxy?.postEvent) return;

    event?.preventDefault();
    proxy.postEvent("web_app_close", "{}");
  }
}
