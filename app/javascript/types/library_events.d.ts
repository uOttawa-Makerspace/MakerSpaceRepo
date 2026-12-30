// Events that packages dispatch and the page scripts listen to, and the
// elements of those packages, limited to what the scripts read. Declarations
// only, nothing here is built.
export {};

declare global {
  // a file in a trix editor's document (Trix's Attachment), which lets go of
  // the file once it is stored
  interface TrixAttachment {
    file?: File | null;
    hasAttribute(name: string): boolean;
  }

  // the same file as the events hand it over (Trix's ManagedAttachment)
  interface TrixManagedAttachment extends TrixAttachment {
    remove(): void;
  }

  interface TrixEditorElement extends HTMLElement {
    value: string;
    editor?: { getDocument(): { getAttachments(): TrixAttachment[] } };
  }

  interface HTMLElementTagNameMap {
    "trix-editor": TrixEditorElement;
  }

  interface DocumentEventMap {
    "trix-file-accept": Event & { target: HTMLElement; file: File };
    "trix-attachment-add": Event & { attachment: TrixManagedAttachment };
  }

  // Active Storage dispatches on the file input, with the upload's id and file.
  // Action Text dispatches on the editor, with the attachment and neither of
  // those, and has no initialize.
  type DirectUploadEvent<
    Detail,
    Target extends HTMLElement = HTMLElement,
  > = CustomEvent<Detail> & { readonly target: Target };

  interface WindowEventMap {
    "direct-upload:initialize": DirectUploadEvent<
      { id: number; file: File },
      HTMLInputElement
    >;
    "direct-upload:start": DirectUploadEvent<{ id?: number }>;
    "direct-upload:progress": DirectUploadEvent<{
      id?: number;
      progress: number;
    }>;
    "direct-upload:error": DirectUploadEvent<{
      id?: number;
      file?: File;
      error: string;
      attachment?: TrixManagedAttachment;
    }>;
    "direct-upload:end": DirectUploadEvent<{ id?: number }>;
  }

  // Bootstrap's carousel, as it starts to move from one slide to another
  interface HTMLElementEventMap {
    "slide.bs.carousel": Event & { from: number; to: number };
  }
}
