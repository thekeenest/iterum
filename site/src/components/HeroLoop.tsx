import { useEffect, useRef, useState } from "react";
import { useCalm } from "../calm";
import { AnimatePresence, motion } from "motion/react";

type Status = "idle" | "queued" | "sent" | "done" | "needs";
type Lane = { harness: string; model: string; folder: string };
type Take = { feature: string; scope: string; replies: { status: "done" | "needs"; text: string }[] };

const LANES: Lane[] = [
  { harness: "claude", model: "opus-5.5", folder: "api-server" },
  { harness: "codex", model: "gpt-6.1", folder: "web-app" },
  { harness: "pi", model: "glm-5.3", folder: "docs" },
];

// Demo content: three takes of one prompt, each with different blanks.
const TAKES: Take[] = [
  {
    feature: "rate limiting on /v1",
    scope: "production-ready",
    replies: [
      { status: "done", text: "Token bucket on /v1/*, 429 with Retry-After. 14 tests pass." },
      { status: "done", text: "Limiter middleware added; limits read from env." },
      { status: "needs", text: "Allow writing docs/rate-limits.md?" },
    ],
  },
  {
    feature: "cursor pagination",
    scope: "minimal",
    replies: [
      { status: "done", text: "paginate() takes a cursor; page size capped at 100." },
      { status: "needs", text: "Run the migration on the dev database?" },
      { status: "done", text: "Documented the cursor format in api.md." },
    ],
  },
  {
    feature: "offline sync",
    scope: "production-ready",
    replies: [
      { status: "done", text: "Queue in SQLite, replays on reconnect. 9 tests." },
      { status: "done", text: "Conflict banner in web-app; last write wins." },
      { status: "done", text: "Wrote the sync section of the guide." },
    ],
  },
];

const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));

type Frame = {
  take: number;
  feature: string;
  scope: string;
  typing: "feature" | "scope" | null;
  pressed: boolean;
  lanes: Status[];
  played: number;
};

const finalFrame = (take: number, played: number): Frame => ({
  take,
  feature: TAKES[take].feature,
  scope: TAKES[take].scope,
  typing: null,
  pressed: false,
  lanes: TAKES[take].replies.map((r) => r.status),
  played,
});

export function HeroLoop() {
  const reduce = useCalm();
  const [f, setF] = useState<Frame>(() => finalFrame(0, 4));
  const [again, setAgain] = useState(0);
  const root = useRef<HTMLDivElement>(null);
  const visible = useRef(true);

  useEffect(() => {
    if (reduce) { setF(finalFrame(0, 4)); return; }
    const io = new IntersectionObserver(([e]) => { visible.current = e.isIntersecting; }, { threshold: 0.15 });
    if (root.current) io.observe(root.current);
    let alive = true;
    const set = (p: Partial<Frame>) => alive && setF((o) => ({ ...o, ...p }));
    const wait = async (ms: number) => {
      await sleep(ms);
      while (alive && (!visible.current || document.hidden)) await sleep(250);
    };
    const type = async (key: "feature" | "scope", text: string) => {
      set({ typing: key, [key]: "" } as Partial<Frame>);
      await wait(320);
      for (let i = 1; i <= text.length && alive; i++) {
        set({ [key]: text.slice(0, i) } as Partial<Frame>);
        await sleep(34 + Math.random() * 38);
      }
      await wait(260);
    };
    (async () => {
      let take = 0, played = 4;
      setF({ take, feature: "", scope: "", typing: null, pressed: false, lanes: ["idle", "idle", "idle"], played });
      await wait(700);
      while (alive) {
        const t = TAKES[take];
        await type("feature", t.feature);
        await type("scope", t.scope);
        set({ typing: null });
        await wait(380);
        set({ pressed: true });
        await wait(260);
        // The second agent is mid-turn, so its copy waits in the queue.
        set({ pressed: false, lanes: ["sent", "queued", "sent"], played: ++played });
        await wait(1300);
        set({ lanes: [t.replies[0].status, "sent", "sent"] });
        await wait(900);
        set({ lanes: [t.replies[0].status, "sent", t.replies[2].status] });
        await wait(1100);
        set({ lanes: t.replies.map((r) => r.status) });
        await wait(3200);
        // Back to the start of the repeat.
        take = (take + 1) % TAKES.length;
        alive && setAgain((n) => n + 1);
        set({ take, feature: "", scope: "", lanes: ["idle", "idle", "idle"] });
        await wait(900);
      }
    })();
    return () => { alive = false; io.disconnect(); };
  }, [reduce]);

  const take = TAKES[f.take];

  return (
    <div ref={root} className="relative" aria-label="Demo: one prompt, its blanks filled three ways, run in three agents" role="img">
      <div className="flex items-stretch gap-3 sm:gap-5">
        <BandSign />
        <div className="relative flex-1 min-w-0 overflow-hidden rounded-[18px] bg-ground-deep/80 backdrop-blur-md shadow-[0_0_0_1px_rgb(255_255_255/0.07),0_40px_90px_-30px_rgb(0_0_0/0.85)]">
          <div className="grid grid-cols-[minmax(0,1fr)] md:grid-cols-[minmax(0,1fr)_minmax(0,1fr)] xl:grid-cols-[minmax(0,1.25fr)_minmax(0,0.85fr)_minmax(0,1.1fr)]">
            {/* The page */}
            <div className="p-5 sm:p-7 xl:p-8 md:col-span-2 xl:col-span-1">
              <div className="font-serif text-[1.65rem] leading-tight tracking-[-0.015em]">Ship a feature</div>
              <div className="mt-2 flex items-center gap-2 text-[0.78rem] text-slate">
                <span className="size-2 shrink-0 rounded-full bg-[#3fb6a8]" />
                <span className="truncate">Engineering / Daily Agent Work</span>
                <span className="ml-auto shrink-0 tnum text-ash">played {f.played}×</span>
              </div>
              <div className="mt-6 space-y-3.5 font-serif text-[1.02rem] leading-[1.6] text-ink/90">
                <p><span className="mono text-slate underline decoration-slate/40 underline-offset-4">{"{{> Staff Engineer}}"}</span></p>
                <p>
                  Implement <Blank name="feature" /> in <Blank name="stack" extra=" = the existing code" />.
                </p>
                <p>Scope: <Blank name="scope" extra=": minimal | production-ready" />.</p>
                <p className="text-ink/75">Plan in 3–7 steps, then execute. Commit nothing until I confirm.</p>
              </div>
            </div>

            {/* Blanks */}
            <div className="p-5 sm:p-7 xl:p-8 flex flex-col border-t xl:border-t-0 xl:border-l border-white/[0.07]">
              <Label>Blanks</Label>
              <Field name="feature" value={f.feature} typing={f.typing === "feature"} />
              <Field name="stack" value="the existing code" hint="default" className="max-sm:hidden" />
              <Field name="scope" value={f.scope} typing={f.typing === "scope"} menu />
              <div className="mt-auto pt-6 flex items-center gap-2.5">
                <motion.div
                  animate={{ backgroundColor: f.pressed ? "#B02E46" : "#8E2236" }}
                  transition={{ duration: 0.18 }}
                  className="h-9 px-4 shrink-0 whitespace-nowrap rounded-full flex items-center gap-2 text-[0.82rem] font-semibold text-white shadow-[inset_0_1px_0_rgb(255_255_255/0.18)]"
                >
                  Run in 3
                  <span className="text-white/70 font-medium">⌘R</span>
                </motion.div>
                <span className="text-[0.75rem] text-ash">claude, codex, pi</span>
              </div>
            </div>

            {/* Runs */}
            <div className="p-5 sm:p-7 xl:p-8 border-t md:border-l xl:border-t-0 border-white/[0.07]">
              <Label>Runs</Label>
              <ul className="mt-3 space-y-4">
                {LANES.map((lane, i) => (
                  <LaneRow key={lane.harness} lane={lane} status={f.lanes[i]} reply={take.replies[i].text} feature={take.feature} />
                ))}
              </ul>
            </div>
          </div>
        </div>
        <BandSign end pulse={again} />
      </div>
    </div>
  );
}

function Label({ children }: { children: string }) {
  return <div className="text-[0.68rem] font-semibold tracking-[0.12em] uppercase text-slate">{children}</div>;
}

function Blank({ name, extra = "" }: { name: string; extra?: string }) {
  return (
    <span className="blank sm:whitespace-nowrap">
      <span className="blank-brace">{"{{"}</span>{name}<span className="font-normal opacity-70">{extra}</span><span className="blank-brace">{"}}"}</span>
    </span>
  );
}

function Field({ name, value, typing = false, hint, menu = false, className = "" }: { name: string; value: string; typing?: boolean; hint?: string; menu?: boolean; className?: string }) {
  return (
    <div className={`mt-4 ${className}`}>
      <div className="flex text-[0.75rem] text-slate">
        {name}
        {hint && <span className="ml-auto text-ash">{hint}</span>}
      </div>
      <div
        className={`mt-1.5 h-9 px-3 rounded-[7px] flex items-center text-[0.86rem] bg-white/[0.06] transition-shadow duration-300 ${
          typing ? "shadow-[inset_0_0_0_1.5px_rgb(208_86_107/0.75)]" : "shadow-[inset_0_0_0_1px_rgb(255_255_255/0.06)]"
        }`}
      >
        <span className="truncate">{value}</span>
        {typing && <span className="caret" />}
        {menu && <svg viewBox="0 0 10 14" className="ml-auto w-2 h-3 text-slate" fill="none" stroke="currentColor" strokeWidth="1.4"><path d="M2 5l3-3 3 3M2 9l3 3 3-3" /></svg>}
      </div>
    </div>
  );
}

function LaneRow({ lane, status, reply, feature }: { lane: Lane; status: Status; reply: string; feature: string }) {
  const label = { idle: "", queued: "queued", sent: "sent", done: "done", needs: "needs you" }[status];
  const line =
    status === "done" || status === "needs" ? reply
    : status === "queued" ? "Sends when this turn ends"
    : status === "sent" ? `Implement ${feature} in the existing code…`
    : "Waiting for a prompt";
  return (
    <li className="flex gap-3">
      <span className="mt-[3px] size-4 shrink-0 grid place-items-center">
        <StatusGlyph status={status} />
      </span>
      <div className="min-w-0 flex-1">
        <div className="flex items-baseline gap-2">
          <span className="text-[0.86rem] font-semibold text-ink">{lane.harness}</span>
          <span className="text-[0.74rem] text-ash truncate">{lane.model} · {lane.folder}</span>
          <AnimatePresence mode="wait">
            <motion.span
              key={label}
              initial={{ opacity: 0, y: 3 }}
              animate={{ opacity: 1, y: 0 }}
              exit={{ opacity: 0, y: -3 }}
              transition={{ duration: 0.25 }}
              className={`lane-status ml-auto shrink-0 ${status === "needs" ? "text-wine" : status === "done" ? "text-ink" : "text-slate"}`}
            >
              {label}
            </motion.span>
          </AnimatePresence>
        </div>
        {/* Two lines are held open while stacked, so a reply never moves the page under the reader. */}
        <div className="max-xl:min-h-[2.2rem]">
          <AnimatePresence mode="wait">
            <motion.p
              key={line}
              initial={{ opacity: 0, filter: "blur(4px)" }}
              animate={{ opacity: 1, filter: "blur(0px)" }}
              exit={{ opacity: 0 }}
              transition={{ duration: 0.4, ease: [0.16, 1, 0.3, 1] }}
              className={`mt-0.5 text-[0.8rem] leading-snug ${status === "idle" ? "text-ash/70" : "text-slate"}`}
            >
              {line}
            </motion.p>
          </AnimatePresence>
        </div>
      </div>
    </li>
  );
}

function StatusGlyph({ status }: { status: Status }) {
  if (status === "done")
    return <svg viewBox="0 0 16 16" className="size-3.5 text-ink" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round"><path d="M3.5 8.5l3 3 6-7" /></svg>;
  if (status === "needs") return <span className="size-2.5 rounded-full bg-wine shadow-[0_0_0_3px_rgb(208_86_107/0.2)]" />;
  if (status === "sent") return <span className="size-2 rounded-full bg-slate" />;
  if (status === "queued") return <span className="size-2.5 rounded-full border-[1.5px] border-slate" />;
  return <span className="size-2 rounded-full bg-white/10" />;
}

/** The repeat barlines that bracket the demo: full height, like a score's, with the dots at the middle. */
function BandSign({ end = false, pulse = 0 }: { end?: boolean; pulse?: number }) {
  const bars = [<span key="h" className="w-[7px] rounded-[1.5px] bg-ink/85" />, <span key="t" className="w-[2px] rounded-[1px] bg-ink/85" />];
  const dots = (
    <span key="d" className="flex flex-col justify-center gap-[10px]">
      {[0, 1].map((i) => (
        <motion.span
          key={`${i}-${pulse}`}
          className="block size-[7px] rounded-full bg-wine"
          initial={pulse ? { scale: 2, opacity: 0.35 } : false}
          animate={{ scale: 1, opacity: 1 }}
          transition={{ duration: 0.9, ease: [0.16, 1, 0.3, 1], delay: i * 0.06 }}
        />
      ))}
    </span>
  );
  return (
    <div className="hidden sm:flex shrink-0 gap-[4px] py-3" aria-hidden>
      {end ? [dots, ...bars.reverse()] : [...bars, dots]}
    </div>
  );
}
