document.addEventListener("DOMContentLoaded", function () {
  window.addEventListener("popstate", function () {
    // the argument is not in the DOM types
    (location as Location & { reload(forceGet: boolean): void }).reload(true);
  });
});
