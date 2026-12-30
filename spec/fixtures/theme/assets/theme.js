const root = window.Shopify.routes.root;
const post = (path, body) =>
  fetch(root + path, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', Accept: 'application/json' },
    body: JSON.stringify(body),
  }).then(async (response) => ({ ok: response.ok, body: await response.json() }));

const replaceSection = (id, html) => {
  document.getElementById(`shopify-section-${id}`).outerHTML = html;
};

const updateCount = async () => {
  const cart = await fetch(`${root}cart.js`).then((response) => response.json());
  document.getElementById('cart-count').textContent = cart.item_count;
};

document.addEventListener('submit', async (event) => {
  if (!event.target.hasAttribute('data-ajax-cart')) return;
  event.preventDefault();
  const response = await fetch(`${root}cart/add.js`, { method: 'POST', body: new FormData(event.target) });
  const result = await response.json();
  await updateCount();
  document.getElementById('message').textContent = response.ok ? `Added ${result.title}` : result.description;
});

document.addEventListener('change', async (event) => {
  if (!event.target.dataset.line) return;
  const result = await post('cart/change.js', {
    line: Number(event.target.dataset.line),
    quantity: Number(event.target.value),
    sections: ['main-cart'],
  });
  if (result.ok) replaceSection('main-cart', result.body.sections['main-cart']);
  await updateCount();
});
