import type { ReactNode } from 'react'
import { cx } from '../../nui/cx'
import { Keycap } from '../Hud/Hud'
import './interact.css'

export interface InteractOption {
  id: string | number
  label: ReactNode
  icon?: ReactNode
}

// An interaction menu pinned to a spot in the world (a prop, a door handle): a column of pills beside the spot, the first
// one level with it. A sand highlight glides to the selected one as the player scrolls, and blinks when `pressed` changes.
// `x` and `y` are the screen position of the spot as a fraction (0-1); update them every frame from the game.
// The menu flips to the left near the right edge and upwards near the bottom. Show it without NUI focus.
export function Interact({
  options,
  index,
  keyName,
  showKey = false,
  x,
  y,
  rows = 6,
  marker = true,
  pressed = 0,
  leaving,
}: {
  options: InteractOption[]
  index: number
  keyName: string
  /** the key on the selected option */
  showKey?: boolean
  x: number
  y: number
  rows?: number
  /** false when the game draws its own marker on the spot */
  marker?: boolean
  /** count up on every use of an option: the highlight blinks */
  pressed?: number
  leaving?: boolean
}) {
  // A window of `rows` options that keeps the selected one in view.
  const start = Math.min(Math.max(0, index - Math.floor(rows / 2)), Math.max(0, options.length - rows))
  const visible = options.slice(start, start + rows)

  return (
    <div
      className={cx('interact', x > 0.78 && 'interact-flip', y > 0.78 && 'interact-up', leaving && 'interact-leaving')}
      style={{ left: `${x * 100}%`, top: `${y * 100}%` }}
    >
      {marker && <span className="interact-marker" />}
      <ul className="interact-list">
        <li className="interact-highlight" style={{ transform: `translateY(calc((var(--pill) + var(--gap)) * ${index - start}))` }}>
          <span key={pressed} className={cx(pressed > 0 && 'interact-pressed')} />
        </li>
        {visible.map((option, i) => {
          const active = start + i === index
          return (
            <li key={option.id} className={cx('interact-option', active && 'active')} style={{ animationDelay: `${i * 35}ms` }}>
              <span className="interact-icon">{option.icon}</span>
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
      </ul>
    </div>
  )
}
