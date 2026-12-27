import type { ReactNode } from 'react'
import { cx } from '../../nui/cx'
import { Keycap } from '../Hud/Hud'
import './interact.css'

export interface InteractOption {
  id: string | number
  label: ReactNode
  icon?: ReactNode
}

// An interaction menu beside a spot in the world (a prop, a door handle): a column of plates, all as long as the longest
// option. The selected one is taller, on a sand slab that glides to the next one as the player scrolls and gives a little
// when `pressed` changes. `left` and `top` are where the spot is on the page, in pixels: a dot marks it.
export function Interact({
  options,
  index,
  keyName,
  showKey = false,
  left,
  top,
  rows = 6,
  pressed = 0,
  leaving,
}: {
  options: InteractOption[]
  index: number
  keyName: string
  /** the key on the selected option */
  showKey?: boolean
  left: number
  top: number
  rows?: number
  /** count up on every use of an option: the highlight blinks */
  pressed?: number
  leaving?: boolean
}) {
  // A window of `rows` options that keeps the selected one in view.
  const start = Math.min(Math.max(0, index - Math.floor(rows / 2)), Math.max(0, options.length - rows))
  const visible = options.slice(start, start + rows)

  return (
    <div
      className={cx('interact', leaving && 'interact-leaving')}
      style={{ left, top }}
    >
      <span className="interact-marker" />
      <ul className="interact-list">
        <li className="interact-highlight" style={{ transform: `translateY(calc((var(--row) + var(--gap)) * ${index - start}))` }}>
          <span key={pressed} className={cx(pressed > 0 && 'interact-pressed')} />
        </li>
        {visible.map((option, i) => {
          const active = start + i === index
          return (
            <li key={option.id} className={cx('interact-option', active && 'active')} style={{ animationDelay: `${i * 35}ms` }}>
              {option.icon && <span className="interact-icon">{option.icon}</span>}
              <span className="interact-label">{option.label}</span>
              {showKey && active && <Keycap>{keyName}</Keycap>}
            </li>
          )
        })}
        {options.length > rows && (
          <li className="interact-count num">
            {index + 1} / {options.length}
          </li>
        )}
        {/* Never seen: every option at the size it has when selected, so the menu keeps its length while scrolling. */}
        <li className="interact-sizer" aria-hidden>
          {options.map((option) => (
            <div key={option.id} className="interact-option active">
              {option.icon && <span className="interact-icon" />}
              <span className="interact-label">{option.label}</span>
              {showKey && <Keycap>{keyName}</Keycap>}
            </div>
          ))}
        </li>
      </ul>
    </div>
  )
}
