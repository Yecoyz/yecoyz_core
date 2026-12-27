// True in a normal browser (npm run dev), false inside FiveM: the NUI frame (has invokeNative) and DUI pages (served
// from https://cfx-nui-<resource>/, without invokeNative).
export const isBrowser =
  typeof window !== 'undefined' &&
  !(window as { invokeNative?: unknown }).invokeNative &&
  !window.location.hostname.startsWith('cfx-nui') &&
  window.location.protocol !== 'nui:'

// The resource name, so the same code works in every script. Falls back to `fallback` in the browser.
// Read from the page address first (https://cfx-nui-<resource>/...), which is right for NUI and DUI pages alike. Inside
// a frame on a DUI (an app on yecoyz_tablet) GetParentResourceName exists but returns a placeholder, not the resource.
export function resourceName(fallback = 'yecoyz_resource'): string {
  const host = window.location.hostname
  if (host.startsWith('cfx-nui-')) return host.slice('cfx-nui-'.length)
  const fn = (window as { GetParentResourceName?: () => string }).GetParentResourceName
  if (typeof fn === 'function') {
    const name = fn()
    if (typeof name === 'string' && /^[\w.-]+$/.test(name)) return name
  }
  return fallback
}
