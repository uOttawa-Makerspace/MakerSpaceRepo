// @vitest-environment happy-dom
import { afterEach, describe, expect, it, vi } from "vitest";
import { Application } from "@hotwired/stimulus";
import JobOrderChat from "../../../app/javascript/controllers/job_order_chat_controller.js";

const MINUTE = 60000;
let application;
let fetchMock;

afterEach(() => {
  application?.stop();
  document.body.innerHTML = "";
  vi.useRealTimers();
});

const chatBox = `
  <div id="chat-box" data-controller="job-order-chat"
       data-job-order-chat-url-value="/chat_messages?job_order_id=5"
       data-action="turbo:submit-start->job-order-chat#sending turbo:submit-end->job-order-chat#sent">
    <div id="chat-messages" data-job-order-chat-target="messages"><p>old</p></div>
    <form data-job-order-chat-target="form">
      <input name="chat_message[message]" value="">
      <button id="send" data-job-order-chat-target="send">Send</button>
    </form>
  </div>`;

const settle = () => vi.advanceTimersByTimeAsync(0);

// Starts Stimulus over the page, with fake timers and a fetch that answers `reply`.
async function mount(html = chatBox, reply = "<p>new</p>") {
  vi.useFakeTimers();
  fetchMock = vi.fn(async () => ({ ok: true, text: async () => reply }));
  vi.stubGlobal("fetch", fetchMock);
  document.body.innerHTML = html;
  application = Application.start();
  application.register("job-order-chat", JobOrderChat);
  await settle();
}

const messages = () => document.getElementById("chat-messages");
const submitEvent = (name) =>
  document
    .querySelector("form")
    .dispatchEvent(new Event(name, { bubbles: true }));

describe("job order chat", () => {
  it("reloads the messages of its order every minute", async () => {
    await mount();
    expect(fetchMock).not.toHaveBeenCalled();
    await vi.advanceTimersByTimeAsync(MINUTE);
    expect(fetchMock).toHaveBeenCalledTimes(1);
    expect(fetchMock).toHaveBeenCalledWith("/chat_messages?job_order_id=5", {
      headers: { Accept: "text/html" },
      signal: expect.any(AbortSignal),
    });
    expect(messages().innerHTML).toBe("<p>new</p>");
  });

  it("stops reloading once the chat box leaves the page", async () => {
    await mount();
    document.body.innerHTML = "<p>another page</p>";
    await settle();
    await vi.advanceTimersByTimeAsync(5 * MINUTE);
    expect(fetchMock).not.toHaveBeenCalled();
  });

  it("keeps one reload running when the page is drawn again", async () => {
    await mount();
    for (let i = 0; i < 3; i += 1) {
      document.body.innerHTML = chatBox;
      await settle();
    }
    await vi.advanceTimersByTimeAsync(MINUTE);
    expect(fetchMock).toHaveBeenCalledTimes(1);
  });

  it("disables send while a message is sent, then clears the field and reloads", async () => {
    await mount();
    const send = document.getElementById("send");
    const field = document.querySelector("input");
    field.value = "Hello";
    submitEvent("turbo:submit-start");
    expect(send.disabled).toBe(true);
    submitEvent("turbo:submit-end");
    expect(send.disabled).toBe(false);
    expect(field.value).toBe("");
    expect(fetchMock).toHaveBeenCalledTimes(1);
    await settle();
    expect(messages().innerHTML).toBe("<p>new</p>");
  });

  it("keeps the messages shown when the reload answers nothing", async () => {
    await mount(chatBox, "  ");
    submitEvent("turbo:submit-end");
    await settle();
    expect(messages().innerHTML).toBe("<p>old</p>");
  });

  it("keeps the messages shown when the server refuses the reload", async () => {
    await mount();
    fetchMock.mockImplementation(async () => ({
      ok: false,
      text: async () => "<p>error page</p>",
    }));
    await vi.advanceTimersByTimeAsync(MINUTE);
    expect(messages().innerHTML).toBe("<p>old</p>");
  });

  it("drops an answer that arrives after the box has left the page", async () => {
    await mount();
    let answer;
    fetchMock.mockImplementation(
      () => new Promise((resolve) => (answer = resolve)),
    );
    const box = messages();
    await vi.advanceTimersByTimeAsync(MINUTE);
    const signal = fetchMock.mock.calls[0][1].signal;
    document.body.innerHTML = "<p>another page</p>";
    await settle();
    expect(signal.aborted).toBe(true);
    expect(signal.reason.name).toBe("AbortError");
    answer({ ok: true, text: async () => "<p>late</p>" });
    await settle();
    expect(box.innerHTML).toBe("<p>old</p>");
  });

  it("stops quietly when the reload it started is aborted", async () => {
    await mount();
    fetchMock.mockImplementation(async () => {
      throw new DOMException("aborted", "AbortError");
    });
    await vi.advanceTimersByTimeAsync(MINUTE);
    expect(messages().innerHTML).toBe("<p>old</p>");
  });

  it("stops quietly when the box leaves the page while the answer is read", async () => {
    await mount();
    let failRead;
    fetchMock.mockImplementation(async () => ({
      ok: true,
      text: () => new Promise((_resolve, reject) => (failRead = reject)),
    }));
    const controller = application.getControllerForElementAndIdentifier(
      document.getElementById("chat-box"),
      "job-order-chat",
    );
    const box = messages();
    const reload = controller.refresh();
    await settle();
    document.body.innerHTML = "<p>another page</p>";
    await settle();
    failRead(new DOMException("aborted", "AbortError"));
    await expect(reload).resolves.toBeUndefined();
    expect(box.innerHTML).toBe("<p>old</p>");
  });

  it("passes on a reload that fails for another reason", async () => {
    await mount();
    const controller = application.getControllerForElementAndIdentifier(
      document.getElementById("chat-box"),
      "job-order-chat",
    );
    fetchMock.mockImplementation(async () => {
      throw new TypeError("offline");
    });
    await expect(controller.refresh()).rejects.toThrow("offline");
  });

  // The behaviour as it is: the field is cleared and the messages reloaded
  // even when the server refused the message.
  it("clears the field and reloads after a refused message too", async () => {
    await mount();
    const field = document.querySelector("input");
    field.value = "Hello";
    document.querySelector("form").dispatchEvent(
      new CustomEvent("turbo:submit-end", {
        bubbles: true,
        detail: { success: false },
      }),
    );
    expect(field.value).toBe("");
    expect(fetchMock).toHaveBeenCalledTimes(1);
  });

  // A box 100px high over 300px of messages, scrolled to `top`.
  function scrolledTo(top) {
    const box = messages();
    let scrollTop = top;
    Object.defineProperty(box, "clientHeight", { value: 100 });
    Object.defineProperty(box, "scrollHeight", { value: 300 });
    Object.defineProperty(box, "scrollTop", {
      get: () => scrollTop,
      set: (value) => {
        scrollTop = value;
      },
    });
    return box;
  }

  it("follows the newest message when the reader was at the end", async () => {
    await mount();
    const box = scrolledTo(200);
    await vi.advanceTimersByTimeAsync(MINUTE);
    expect(box.scrollTop).toBe(300);
  });

  it("leaves the reader where they were when reading older messages", async () => {
    await mount();
    const box = scrolledTo(50);
    await vi.advanceTimersByTimeAsync(MINUTE);
    expect(box.scrollTop).toBe(50);
  });
});
