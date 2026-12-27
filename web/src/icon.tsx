import { icons } from 'lucide-react'
import { lucideName } from './faIcons'

// 'door-open' -> the lucide DoorOpen icon. Font Awesome names, which most other scripts use, get their lucide twin (faIcons.ts).
// Unknown names show no icon.
export function icon(given?: string) {
  if (!given) return undefined
  const find = (name: string) => icons[name.replace(/(^|[-_ ])(\w)/g, (_, __, c: string) => c.toUpperCase()) as keyof typeof icons]
  const Icon = find(lucideName(given, (name) => find(name) !== undefined))
  return Icon ? <Icon size={15} strokeWidth={2.25} /> : undefined
}
