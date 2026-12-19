import { motion } from "motion/react";

/** The repeat sign from written music: a heavy bar, a thin bar and two dots. `end` mirrors it (:‖). */
export function RepeatSign({
  end = false,
  className = "",
  dots = "#D0566B",
  bars = "currentColor",
  pulse = 0,
  title,
}: {
  end?: boolean;
  className?: string;
  dots?: string;
  bars?: string;
  /** Change this number to make the dots answer once (each time the music goes back). */
  pulse?: number;
  title?: string;
}) {
  // Drawn on a 40 × 100 grid: heavy bar 10 wide, gap 6, thin bar 3, gap 7, dots r 5.
  const g = end
    ? { heavy: 30, thin: 21, dot: 9 }
    : { heavy: 0, thin: 16, dot: 31 };
  return (
    <svg viewBox="0 0 40 100" className={className} role={title ? "img" : undefined} aria-label={title} aria-hidden={title ? undefined : true}>
      <rect x={g.heavy} y="0" width="10" height="100" rx="1.5" fill={bars} />
      <rect x={g.thin} y="0" width="3" height="100" rx="1" fill={bars} />
      {[38, 62].map((cy, i) => (
        <motion.circle
          key={`${cy}-${pulse}`}
          cx={g.dot}
          cy={cy}
          r="5"
          fill={dots}
          initial={pulse ? { scale: 1.9, opacity: 0.4 } : false}
          animate={{ scale: 1, opacity: 1 }}
          transition={{ duration: 0.9, ease: [0.16, 1, 0.3, 1], delay: i * 0.06 }}
          style={{ transformOrigin: `${g.dot}px ${cy}px` }}
        />
      ))}
    </svg>
  );
}

/** The app's mark: the sign on the icon's tile, for the nav and footer. */
export function Mark({ className = "" }: { className?: string }) {
  return (
    <svg viewBox="0 0 32 32" className={className} aria-hidden>
      <rect width="32" height="32" rx="8" fill="#1d1b1a" />
      <rect x="9" y="8" width="4.2" height="16" rx="0.8" fill="#ECE9E1" />
      <rect x="15.4" y="8" width="1.5" height="16" rx="0.5" fill="#ECE9E1" />
      <circle cx="21.6" cy="13.4" r="2.1" fill="#D0566B" />
      <circle cx="21.6" cy="18.6" r="2.1" fill="#D0566B" />
    </svg>
  );
}
