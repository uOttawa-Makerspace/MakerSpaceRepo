// A repository report shows its spinner while it is sent.
document.addEventListener("turbo:load", function () {
  [...document.getElementsByClassName("repository_report")].forEach(
    function (element) {
      // Show the spinner only once the (confirmed) form is really submitted.
      const form = element.closest("form") || element;
      form.addEventListener("turbo:submit-start", function () {
        [...document.querySelectorAll<HTMLElement>(".spinner")].forEach(
          function (element) {
            element.style.display = "inline-block";
          },
        );
      });
    },
  );
});
