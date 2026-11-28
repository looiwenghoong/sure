import { Controller } from "@hotwired/stimulus";

// Telegram opens the Mini App with its signed initData in the URL fragment,
// which never reaches the server. Reload with it in the query instead.
export default class extends Controller {
  static targets = ["opening", "fallback"];

  connect() {
    const initData = new URLSearchParams(window.location.hash.slice(1)).get(
      "tgWebAppData",
    );

    if (initData) {
      const url = new URL(window.location.href);
      url.hash = "";
      url.searchParams.set("init_data", initData);
      window.location.replace(url.toString());
    } else {
      this.openingTarget.classList.add("hidden");
      this.fallbackTarget.classList.remove("hidden");
    }
  }
}
