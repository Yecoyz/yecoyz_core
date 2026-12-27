// Font Awesome names -> lucide names, for options that come from scripts written for ox_target.
const twins: Record<string, string> = {
  'shopping-basket': 'shopping-basket', 'basket-shopping': 'shopping-basket', 'cart-shopping': 'shopping-cart', 'car-side': 'car', 'car-rear': 'car', 'car-on': 'car',
  'user-lock': 'lock', 'gas-pump': 'fuel', 'file-signature': 'file-pen', 'truck-pickup': 'truck', 'triangle-exclamation': 'triangle-alert',
  taxi: 'car-taxi-front', 'person-walking': 'footprints', 'magnifying-glass': 'search', 'laptop-code': 'laptop', 'hourglass-start': 'hourglass',
  'hourglass-half': 'hourglass', 'hourglass-end': 'hourglass', handcuffs: 'link', 'hand-holding': 'hand-helping', comments: 'messages-square',
  chair: 'armchair', 'box-open': 'package-open', box: 'package', water: 'waves', 'walkie-talkie': 'radio', unlock: 'lock-open', 'truck-ramp-box': 'truck',
  'truck-fast': 'truck', trash: 'trash-2', 'trash-can': 'trash-2', dumpster: 'trash-2', toolbox: 'wrench', 'screwdriver-wrench': 'wrench', tools: 'wrench', 'spray-can': 'spray-can',
  screwdriver: 'wrench', 'sack-dollar': 'banknote', ring: 'gem', 'plane-departure': 'plane-takeoff', 'pizza-slice': 'pizza',
  'person-running': 'footprints', 'person-hiking': 'footprints', 'person-half-dress': 'shirt', person: 'user', male: 'user', 'people-pulling': 'users',
  'people-carry': 'users', 'person-walking-with-cane': 'user', 'paint-brush': 'paintbrush', 'notes-medical': 'clipboard-plus',
  'money-check': 'banknote', 'money-bill': 'banknote', 'money-bill-wave': 'banknote', message: 'message-square', 'list-ul': 'list', icicles: 'snowflake',
  'hand-point-up': 'pointer', 'hand-point-down': 'pointer', 'hand-holding-heart': 'heart-handshake', gun: 'crosshair', 'glass-water': 'glass-water',
  fire: 'flame', 'flask-vial': 'flask-conical', 'file-invoice': 'file-text', faucet: 'droplet', 'face-angry': 'angry', cube: 'box', fly: 'bug',
  'compass-drafting': 'drafting-compass', 'cloud-arrow-up': 'cloud-upload', city: 'building-2', 'circle-xmark': 'circle-x', xmark: 'x', 'circle-info': 'info',
  'cash-register': 'receipt', 'car-battery': 'battery-charging', bullseye: 'target', bucket: 'paint-bucket', 'bottle-water': 'milk',
  'book-bookmark': 'book-marked', bong: 'cigarette', bolt: 'zap', 'arrow-right-long': 'arrow-right', 'arrow-left-long': 'arrow-left',
  tshirt: 'shirt', hanger: 'shirt', 'right-to-bracket': 'log-in', 'right-from-bracket': 'log-out', 'pen-to-square': 'square-pen', hashtag: 'hash',
  'user-large-slash': 'user-x', 'box-archive': 'archive', house: 'house', home: 'house', gear: 'settings', cog: 'settings', vial: 'test-tube', syringe: 'syringe',
  'kit-medical': 'briefcase-medical', 'heart-pulse': 'heart-pulse', 'mug-hot': 'coffee', 'mug-saucer': 'coffee', burger: 'sandwich',
}

const styles = new Set(['solid', 'regular', 'brands', 'light', 'thin', 'duotone', 'fw', 'lg', 'xl'])

// 'fa-solid fa-gas-pump', 'fas fa-gas-pump' and 'gas-pump' -> 'fuel'. Lucide names come back as they are.
export function lucideName(name: string, isLucide: (name: string) => boolean) {
  const words = name.trim().split(/\s+/)
  const picked = words.map((w) => w.replace(/^fa-/, '')).find((w, i) => !styles.has(w) && !/^fa[srlbdt]?$/.test(words[i])) ?? name
  const isFa = words.some((w) => w.startsWith('fa-'))
  return !isFa && isLucide(picked) ? picked : (twins[picked] ?? picked)
}
