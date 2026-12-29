export function fadeOut(element, duration) {
  let periods = duration / 100;
  let opacity = 1;
  let interval = setInterval(() => {
    opacity -= 0.01;
    element.style.opacity = opacity;
    if (opacity <= 0) {
      clearInterval(interval);
    }
  }, periods);
}
document.addEventListener("turbo:load", function () {
  // Can't find any references to this class other than this file and CSS. I can't tell where/if it gets assigned.
  // document.getElementsByClassName("select-styled").forEach(function(element){
  //   if (element.value == "Other"){
  //     fadeIn(element,1000);
  //   }else{
  //     fadeOut(element,1000);
  //   }
  // });

  [...document.getElementsByClassName("repository_report")].forEach(
    function (element) {
      // Show the spinner only once the (confirmed) form is really submitted.
      const form = element.closest("form") || element;
      form.addEventListener("turbo:submit-start", function () {
        [...document.getElementsByClassName("spinner")].forEach(
          function (element) {
            element.style.display = "inline-block";
          },
        );
      });
    },
  );
});
