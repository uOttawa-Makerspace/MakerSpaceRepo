import { oncePerElement, onEveryPageLoad } from "../src/on_page.js";

// The pictures picked for a question are shown under the input.
const bindPictureInput = oncePerElement((pictureInput: HTMLInputElement) =>
  pictureInput.addEventListener("change", function (event) {
    var files = (event.target as HTMLInputElement).files!;
    var image = files;
    for (var i = 0; i < files.length; i++) {
      var reader = new FileReader();
      reader.onload = function (file) {
        var img = new Image();
        img.src = file.target!.result as string;
        document.getElementById("image-target")!.insertBefore(img, null);
      };
      reader.readAsDataURL(image[i]);
    }
  }),
);

onEveryPageLoad(() => {
  bindPictureInput(
    document.getElementById("pictureInput") as HTMLInputElement | null,
  );
});
