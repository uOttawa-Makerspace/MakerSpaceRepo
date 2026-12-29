// A new element with its attributes and what it holds. A text goes in as text,
// never as markup.
export function element(tag, attributes, ...children) {
  const node = document.createElement(tag);
  Object.entries(attributes).forEach(([name, value]) =>
    node.setAttribute(name, value),
  );
  node.append(...children);
  return node;
}
