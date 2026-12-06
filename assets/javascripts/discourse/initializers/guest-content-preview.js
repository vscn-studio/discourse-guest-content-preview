import EmberObject from "@ember/object";
import { registerDestructor } from "@ember/destroyable";
import { ajax } from "discourse/lib/ajax";
import { apiInitializer } from "discourse/lib/api";

// Let the browser follow the per-post redirect through the server's login route.
function followLoginLink(event) {
  event.stopPropagation();
}

export default apiInitializer((api) => {
  api.decorateCookedElement(
    (element) => {
      element
        .querySelector(".guest-content-preview-footer a")
        ?.addEventListener("click", followLoginLink);
    },
    { id: "guest-content-preview-login" }
  );

  const bus = api.container.lookup("service:message-bus");
  const site = api.container.lookup("service:site");
  let revision = 0;

  async function refreshBanner(message) {
    const current = ++revision;
    if (!message?.guest_content_preview_refresh) {
      return;
    }

    const data = await ajax("/site/banner.json").catch(() => null);
    if (data && current === revision) {
      site.set("banner", data.key ? EmberObject.create(data) : null);
    }
  }

  bus.subscribe("/site/banner", refreshBanner);
  registerDestructor(site, () => {
    revision++;
    bus.unsubscribe("/site/banner", refreshBanner);
  });
});
