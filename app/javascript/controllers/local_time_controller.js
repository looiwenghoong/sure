import { Controller } from "@hotwired/stimulus";

// Shows a <time datetime="…"> in the viewer's own time zone and locale.
export default class extends Controller {
  connect() {
    const date = new Date(this.element.getAttribute("datetime"));
    if (Number.isNaN(date.getTime())) return;

    this.element.textContent = date.toLocaleString(undefined, {
      dateStyle: "medium",
      timeStyle: "short",
    });
  }
}
