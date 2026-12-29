document.addEventListener("DOMContentLoaded", () => {
  [...document.getElementsByClassName("snc-delete-button")].forEach((btn) =>
    btn.addEventListener("click", (el) => {
      (
        (el.target as Element).closest("button")!.parentNode as Element
      ).remove();
    }),
  );

  document.getElementById("new-snc")!.addEventListener("click", () => {
    const clone = document
      .getElementById("new-link-input")!
      .cloneNode(true) as HTMLElement;
    document.getElementById("link-container")!.append(clone);
    clone.removeAttribute("id");
    clone.querySelectorAll("input").forEach((input) => {
      input.value = input.defaultValue;
    });
    clone.querySelector("button")!.addEventListener("click", (el) => {
      (
        (el.target as Element).closest("button")!.parentNode as Element
      ).remove();
    });
    clone.style.visibility = "visible";
  });
});
