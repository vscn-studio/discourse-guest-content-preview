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
});
