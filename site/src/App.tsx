import { Fragment, lazy, Suspense, useEffect, useRef, useState, type ReactNode } from "react";
import { useCalm } from "./calm";
import { motion, useScroll, useTransform } from "motion/react";
import { Mark, RepeatSign } from "./components/RepeatSign";
import { DownloadButton, GitHubGlyph, GlassFilter, REPO, RELEASES } from "./components/Glass";
import { HeroLoop } from "./components/HeroLoop";

const ShaderField = lazy(() => import("./components/ShaderField"));
const ease = [0.16, 1, 0.3, 1] as const;

export default function App() {
  return (
    <>
      <GlassFilter />
      <Nav />
      <main>
        <Hero />
        <WriteOnce />
        <RunAnywhere />
        <FromAnywhere />
        <Reach />
        <FastAndYours />
        <Close />
      </main>
      <Footer />
    </>
  );
}

/* ------------------------------------------------------------------ nav */

function Nav() {
  const [scrolled, setScrolled] = useState(false);
  useEffect(() => {
    const on = () => setScrolled(window.scrollY > 24);
    on();
    window.addEventListener("scroll", on, { passive: true });
    return () => window.removeEventListener("scroll", on);
  }, []);
  return (
    <header
      className={`fixed inset-x-0 top-0 z-50 transition-[background-color,box-shadow] duration-500 ${
        scrolled ? "bg-ground/75 backdrop-blur-xl shadow-[0_1px_0_rgb(255_255_255/0.06)]" : ""
      }`}
    >
      <nav className="mx-auto max-w-[77.5rem] h-16 px-5 sm:px-8 flex items-center gap-3 sm:gap-6">
        <a href="#top" className="flex items-center gap-2.5 no-underline">
          <Mark className="size-7" />
          <span className="font-serif text-[1.3rem] tracking-[-0.01em]">Iterum</span>
        </a>
        <div className="ml-auto hidden md:flex items-center gap-7 text-[0.9rem] text-slate [&>a]:py-2">
          <a className="no-underline hover:text-ink transition-colors" href="#write">Write</a>
          <a className="no-underline hover:text-ink transition-colors" href="#run">Run</a>
          <a className="no-underline hover:text-ink transition-colors" href="#agents">MCP &amp; CLI</a>
          <a className="no-underline hover:text-ink transition-colors flex items-center gap-1.5" href={REPO}>
            <GitHubGlyph /> GitHub
          </a>
        </div>
        <div className="ml-auto md:ml-0">
          <DownloadButton small>Download</DownloadButton>
        </div>
      </nav>
    </header>
  );
}

/* ------------------------------------------------------------------ hero */

function Hero() {
  const reduce = useCalm();
  const enter = (d: number) =>
    reduce ? {} : { initial: { opacity: 0, y: 18, filter: "blur(8px)" }, animate: { opacity: 1, y: 0, filter: "blur(0px)" }, transition: { duration: 1.1, ease, delay: d } };
  return (
    <section id="top" className="relative isolate overflow-hidden pt-28 sm:pt-36 pb-20 sm:pb-28">
      <div className="absolute inset-0 -z-10 bg-[radial-gradient(120%_90%_at_20%_0%,#3a0d18_0%,#1a1110_45%,#161514_75%)]">
        <Suspense fallback={null}>
          <ShaderField />
        </Suspense>
      </div>
      <div className="absolute inset-x-0 bottom-0 h-56 -z-10 bg-gradient-to-b from-transparent to-ground" />

      <div className="mx-auto max-w-[77.5rem] px-5 sm:px-8">
        <div className="grid grid-cols-1 lg:grid-cols-[minmax(0,1.3fr)_minmax(0,0.7fr)] gap-x-14 gap-y-8 items-center">
          <motion.h1 className="display" {...enter(0.05)}>
            Write it once.
            <br />
            <span className="whitespace-nowrap">Run it again.</span>
          </motion.h1>

          <div className="lg:pt-6">
            <motion.p className="lede !text-[1.08rem]" {...enter(0.2)}>
              <strong>The agent-native prompt library for Mac.</strong> Keep the long prompts you give Claude Code, Codex and every agent after them, fill their blanks, press{" "}
              <span className="whitespace-nowrap"><kbd className="key !text-[0.8em] !min-w-0 !h-[1.6em] mx-0.5">⌘R</kbd>,</span> and Iterum types the prompt straight into the agent session you pick.
            </motion.p>
            <motion.div className="cta mt-8 flex flex-wrap items-center gap-3" {...enter(0.32)}>
              <DownloadButton />
              <a className="ghost" href={REPO}>
                <GitHubGlyph /> Source
              </a>
            </motion.div>
            <motion.p className="mt-4 text-[0.8rem] text-slate/90 text-balance" {...enter(0.4)}>
              Free and open source. macOS&nbsp;26, Apple silicon and Intel.
            </motion.p>
          </div>
        </div>

        <motion.div
          className="mt-14 sm:mt-16"
          {...(reduce ? {} : { initial: { opacity: 0, y: 40 }, animate: { opacity: 1, y: 0 }, transition: { duration: 1.3, ease, delay: 0.55 } })}
        >
          <HeroLoop />
          <p className="mt-4 text-center text-[0.75rem] text-ash text-balance">Demo prompt and agents. The blanks change on every repeat.</p>
        </motion.div>
      </div>
    </section>
  );
}

/* ------------------------------------------------------------------ shared */

function Reveal({ children, className = "", delay = 0 }: { children: ReactNode; className?: string; delay?: number }) {
  const reduce = useCalm();
  if (reduce) return <div className={className}>{children}</div>;
  return (
    <motion.div
      className={className}
      initial={{ opacity: 0, y: 28 }}
      whileInView={{ opacity: 1, y: 0 }}
      viewport={{ once: true, margin: "-12% 0px" }}
      transition={{ duration: 1, ease, delay }}
    >
      {children}
    </motion.div>
  );
}

/** A real screenshot that settles into place as it scrolls in. Phones get a close-up they can read, not the whole window shrunk. */
function Shot({ src, alt, w, h, className = "", bare = false, phone }: { src: string; alt: string; w: number; h: number; className?: string; bare?: boolean; phone?: { src: string; w: number; h: number } }) {
  const ref = useRef<HTMLDivElement>(null);
  const reduce = useCalm();
  const { scrollYProgress } = useScroll({ target: ref, offset: ["start end", "start 35%"] });
  const scale = useTransform(scrollYProgress, [0, 1], [0.93, 1]);
  const clip = useTransform(scrollYProgress, [0, 1], ["inset(6% 4% 6% 4% round 18px)", "inset(0% 0% 0% 0% round 14px)"]);
  return (
    <motion.div ref={ref} className={className} style={reduce ? undefined : { scale, clipPath: clip }}>
      <picture>
        {phone && <source media="(max-width: 639px)" srcSet={phone.src} width={phone.w} height={phone.h} />}
        <img src={src} alt={alt} width={w} height={h} loading="eager" decoding="async" className={`w-full h-auto ${bare ? "drop-shadow-[0_30px_50px_rgb(0_0_0/0.6)]" : "shot"}`} />
      </picture>
    </motion.div>
  );
}

function SectionHead({ title, children, id }: { title: ReactNode; children: ReactNode; id?: string }) {
  return (
    <Reveal className="max-w-[47.5rem]">
      <h2 id={id} className="h2 scroll-mt-28">{title}</h2>
      <div className="lede mt-6">{children}</div>
    </Reveal>
  );
}

/* ------------------------------------------------------------------ write once */

const SYNTAX: [string, string][] = [
  ["{{file}}", "a blank you fill in"],
  ["{{lang = Swift}}", "a blank with a default"],
  ["{{tone: terse | warm}}", "a choice"],
  ["{{> Staff Engineer}}", "another prompt, included"],
  ["{{@date}}  {{@clipboard}}", "filled at use time"],
  ["{{@branch}}  {{@diff}}", "read from the folder of the agent you send it to"],
];

function WriteOnce() {
  return (
    <section id="write" className="relative py-24 sm:py-36 scroll-mt-16">
      <div className="mx-auto max-w-[77.5rem] px-5 sm:px-8">
        <SectionHead title="A page built for the long prompt.">
          Prompts live in spaces and projects you define, on a page that stays instant with a 4&nbsp;MB spec. Paste screenshots and drop files right where they belong in the text; Run hands the agent their paths. Drag a prompt to the edge of the list and the list scrolls to meet it.
        </SectionHead>
        <Shot className="mt-14 sm:mt-20 max-sm:max-w-[360px] max-sm:mx-auto" src="img/hero.webp" w={2880} h={1760} phone={{ src: "img/hero-phone.webp", w: 568, h: 916 }} alt="Iterum's main window: spaces, projects and prompts in the library, with the prompt Review this change open." />

        <div className="mt-20 sm:mt-28 grid grid-cols-1 lg:grid-cols-[0.9fr_1.1fr] gap-12 lg:gap-20 items-start">
          <Reveal>
            <h3 className="font-serif text-[clamp(1.75rem,2.6vw,2.4rem)] leading-[1.08] tracking-[-0.02em] max-w-[16ch]">Blanks are plain text you can read.</h3>
            <p className="body mt-5">
              No forms to build. Type a name in double braces and Iterum asks for it when you copy or run. Defaults, choices, includes and context from the agent's own folder use the same notation.
            </p>
            <p className="body mt-4">
              <span className="text-ink">{"{{@diff}}"}</span> sends a diffstat and, when the change is small, the diff itself. It never inlines <span className="text-ink">.env</span> files, keys or anything named like a secret.
            </p>
          </Reveal>
          <Reveal delay={0.08}>
            <dl className="divide-y divide-white/[0.07] border-y border-white/[0.07]">
              {SYNTAX.map(([k, v]) => (
                <div key={k} className="grid grid-cols-[minmax(0,1.15fr)_minmax(0,1fr)] gap-6 py-4">
                  <dt className="blank !no-underline text-[0.95rem] break-words">{k}</dt>
                  <dd className="text-[0.98rem] text-slate font-serif">{v}</dd>
                </div>
              ))}
            </dl>
          </Reveal>
        </div>

        <div className="mt-20 sm:mt-28 grid grid-cols-1 lg:grid-cols-[0.9fr_1.1fr] gap-12 lg:gap-20 items-center">
          <Reveal>
            <h3 className="font-serif text-[clamp(1.75rem,2.6vw,2.4rem)] leading-[1.08] tracking-[-0.02em] max-w-[16ch]">Find, inside the prompt.</h3>
            <p className="body mt-5">
              <Kbd>⌘F</Kbd> marks every match as you type, and <Kbd>↩</Kbd> steps through them. Match case, whole words and regular expressions are one click each.
            </p>
            <p className="body mt-4">
              <Kbd>⌥⌘F</Kbd> adds Replace. Rename a blank everywhere at once, and take it all back with one undo.
            </p>
          </Reveal>
          <Reveal delay={0.08}>
            <FindClip />
          </Reveal>
        </div>
      </div>
    </section>
  );
}

function Kbd({ children }: { children: ReactNode }) {
  return <span className="text-ink whitespace-nowrap">{children}</span>;
}

/** The find bar at work in the real app: silent, looping, and still for people who ask for less motion. */
function FindClip() {
  const reduce = useCalm();
  return (
    <video
      className="shot w-full h-auto"
      src="img/find.mp4"
      poster="img/find-poster.webp"
      width={1216}
      height={900}
      muted
      loop
      playsInline
      autoPlay={!reduce}
      controls={reduce}
      preload="metadata"
      aria-label="Iterum's find bar on the prompt Postgres 16 upgrade runbook: rollback is found ten times, a regular expression finds every blank, and the blank service is renamed to app in three places at once."
    />
  );
}

/* ------------------------------------------------------------------ run anywhere */

const HARNESSES = ["Claude Code", "Codex", "Pi", "OpenCode", "Gemini CLI", "Cursor Agent", "Amp", "Kimi", "Qwen", "Copilot", "Goose", "Droid", "Aider", "Crush", "Kiro"];
const STATES: [string, string, ReactNode][] = [
  ["done", "with the first line of the answer", <svg key="d" viewBox="0 0 16 16" className="size-4" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round"><path d="M3.5 8.5l3 3 6-7" /></svg>],
  ["needs you", "when the agent stops for a permission or a question", <span key="n" className="size-2.5 rounded-full bg-wine shadow-[0_0_0_3px_rgb(208_86_107/0.2)]" />],
  ["queued", "until a busy agent ends its turn", <span key="q" className="size-2.5 rounded-full border-[1.5px] border-slate" />],
  ["sent", "typed into the session and on its way", <span key="s" className="size-2 rounded-full bg-slate" />],
];

function RunAnywhere() {
  return (
    <section id="run" className="relative py-24 sm:py-36 scroll-mt-16 border-t border-white/[0.06]">
      <div className="mx-auto max-w-[77.5rem] px-5 sm:px-8">
        <SectionHead title="Runs straight into your agents.">
          Agent-native means no copy, paste and window-hunting. <strong>Run</strong> finds the agent sessions open on your Mac, in herdr, tmux, Terminal or iTerm2, and types the prompt into the ones you pick. Pick several with ⇥ to send one prompt to all of them, each with its own branch and diff.
        </SectionHead>
      </div>

      <HarnessStaff />

      <div className="mx-auto max-w-[77.5rem] px-5 sm:px-8">
        <div className="grid grid-cols-1 lg:grid-cols-2 gap-14 lg:gap-24 items-center">
          <Shot bare className="max-w-[28.75rem] w-full mx-auto lg:mr-0" src="img/run-detail.webp" w={866} h={1180} alt="The Run in… picker: live agent sessions across harnesses, two picked, and Run in 2." />
          <Reveal>
            <h3 className="font-serif text-[clamp(1.6rem,2.3vw,2.1rem)] leading-[1.1] tracking-[-0.02em]">Know when it's done.</h3>
            <p className="body mt-4">Iterum follows each turn from the harness's own session records, not by scraping the screen.</p>
            <ul className="mt-7 space-y-5">
              {STATES.map(([name, desc, glyph]) => (
                <li key={name} className="flex gap-4">
                  <span className={`mt-1 size-4 grid place-items-center shrink-0 ${name === "done" ? "text-ink" : ""}`}>{glyph}</span>
                  <div>
                    <div className={`text-[0.95rem] font-semibold ${name === "needs you" ? "text-wine" : "text-ink"}`}>{name}</div>
                    <div className="text-[0.92rem] text-slate leading-snug">{desc}</div>
                  </div>
                </li>
              ))}
            </ul>
          </Reveal>
        </div>
      </div>
    </section>
  );
}

function HarnessStaff() {
  const row = [...HARNESSES, ...HARNESSES];
  return (
    <div className="relative my-16 sm:my-24 overflow-hidden staff [--staff-gap:26px] py-10" aria-label={`Works with ${HARNESSES.join(", ")} and more`}>
      <div className="absolute inset-y-0 left-0 w-24 sm:w-48 z-10 bg-gradient-to-r from-ground to-transparent" />
      <div className="absolute inset-y-0 right-0 w-24 sm:w-48 z-10 bg-gradient-to-l from-ground to-transparent" />
      <div className="drift flex w-max items-center" aria-hidden>
        {row.map((h, i) => (
          <span key={i} className="flex items-center">
            <span className="font-serif text-[clamp(2rem,4vw,3.4rem)] tracking-[-0.02em] text-ink/90 px-7 sm:px-10 whitespace-nowrap">{h}</span>
            {i % 5 === 4 ? <RepeatSign end className="h-[2.3rem] w-auto text-ink/35" dots="rgb(208 86 107 / 0.7)" /> : <span className="size-1.5 rounded-full bg-ink/25" />}
          </span>
        ))}
      </div>
    </div>
  );
}

/* ------------------------------------------------------------------ from anywhere */

function FromAnywhere() {
  return (
    <section className="relative py-24 sm:py-36 border-t border-white/[0.06] overflow-hidden">
      <div className="mx-auto max-w-[77.5rem] px-5 sm:px-8 grid grid-cols-1 lg:grid-cols-[0.8fr_1.2fr] gap-14 lg:gap-20 items-center">
        <div>
          <SectionHead title={<>From any app, <span className="whitespace-nowrap">in a keystroke.</span></>}>
            The Quick Panel opens over whatever you're in. Type a few letters, fill the blanks, and send it on.
          </SectionHead>
          <Reveal delay={0.1}>
            <div className="mt-10 flex items-center gap-2 text-[1.35rem]">
              <kbd className="key">⌥</kbd><kbd className="key">⌘</kbd><kbd className="key">P</kbd>
            </div>
            <dl className="mt-8 space-y-3 text-[0.95rem]">
              {[["↩", "pastes into the frontmost app"], ["⌥↩", "runs it in the last agent"], ["⌘R", "picks where to run it"]].map(([k, v]) => (
                <div key={k} className="flex items-center gap-4">
                  <dt className="w-12"><kbd className="key !text-[0.8rem]">{k}</kbd></dt>
                  <dd className="text-slate">{v}</dd>
                </div>
              ))}
            </dl>
          </Reveal>
        </div>
        <Shot className="max-sm:max-w-[360px] max-sm:mx-auto" src="img/quick-panel.webp" w={1520} h={940} phone={{ src: "img/quick-panel-phone.webp", w: 660, h: 866 }} alt="The Quick Panel: a search field over a list of prompts, with Ship a feature selected." />
      </div>
    </section>
  );
}

/* ------------------------------------------------------------------ reach */

const TERM: { cmd: string; note?: string }[] = [
  { cmd: "claude mcp add iterum -- iterum mcp", note: "agents search, render and save prompts" },
  { cmd: 'iterum cast "Review this change" --to %3 --to codex --when-idle --wait' },
  { cmd: 'iterum cast "Hunt a bug" --var symptom="checkout 500s" -c' },
  { cmd: "iterum agents" },
  { cmd: 'cat spec.md | iterum add "Payments spec" --project Work' },
];

function Reach() {
  const ref = useRef<HTMLDivElement>(null);
  const reduce = useCalm();
  const [shown, setShown] = useState(reduce ? TERM.length : 0);
  useEffect(() => {
    if (reduce || !ref.current) return;
    const io = new IntersectionObserver(([e]) => {
      if (!e.isIntersecting) return;
      io.disconnect();
      TERM.forEach((_, i) => setTimeout(() => setShown(i + 1), 350 + i * 420));
    }, { threshold: 0.4 });
    io.observe(ref.current);
    return () => io.disconnect();
  }, [reduce]);
  return (
    <section id="agents" className="relative py-24 sm:py-36 border-t border-white/[0.06] scroll-mt-16">
      <div className="mx-auto max-w-[77.5rem] px-5 sm:px-8">
        <SectionHead title="And your agents reach back.">
          Agent-native works both ways. Over MCP, Claude Code, Codex and the rest search, fill and save prompts in your library. Mark a prompt as an agent command and it becomes <span className="text-ink">/name</span>, with its blanks as arguments. And <strong>Harvest</strong> reads your local agent history to find the prompts you keep retyping.
        </SectionHead>
        <Reveal delay={0.05}>
          <div ref={ref} className="mt-14 rounded-[16px] bg-ground-deep shadow-[0_0_0_1px_rgb(255_255_255/0.07),0_30px_70px_-30px_rgb(0_0_0/0.8)] overflow-hidden">
            <div className="flex items-center gap-2 px-5 h-11 border-b border-white/[0.06]">
              {[0, 1, 2].map((i) => <span key={i} className="size-3 rounded-full bg-white/[0.09]" />)}
              <span className="ml-3 text-[0.78rem] text-ash">zsh</span>
            </div>
            <div className="p-5 sm:p-8 font-mono text-[0.84rem] sm:text-[0.92rem] leading-[1.6] lg:leading-[1.9] max-lg:space-y-3 overflow-x-auto">
              {TERM.map((t, i) => (
                <motion.div
                  key={t.cmd}
                  initial={false}
                  animate={{ opacity: i < shown ? 1 : 0, x: i < shown ? 0 : -6 }}
                  transition={{ duration: 0.5, ease }}
                  className="term-line"
                >
                  <span className="text-wine select-none">❯ </span>
                  <span className="text-ink">{t.cmd.split(" ").map((w, j) => <Fragment key={j}>{j > 0 && " "}<span className="whitespace-nowrap">{w}</span></Fragment>)}</span>
                  {t.note && <span className="text-ash max-lg:block max-lg:indent-0 lg:ml-[3ch]">{"# " + t.note}</span>}
                </motion.div>
              ))}
              <div className="term-line"><span className="text-wine select-none">❯ </span>{shown >= TERM.length && <span className="caret !bg-ink/70" />}</div>
            </div>
          </div>
        </Reveal>
      </div>
    </section>
  );
}

/* ------------------------------------------------------------------ fast and yours */

const BENCH: [string, string, string][] = [
  ["Full-text search", "0.1", "ms"],
  ["Open a 4 MB prompt", "0.5", "ms"],
  ["Save a 4 MB prompt", "53", "ms"],
  ["List 5,000 prompts", "104", "ms"],
];

function FastAndYours() {
  return (
    <section className="relative py-24 sm:py-36 border-t border-white/[0.06]">
      <div className="mx-auto max-w-[77.5rem] px-5 sm:px-8 grid grid-cols-1 lg:grid-cols-2 gap-16 lg:gap-24">
        <Reveal>
          <h2 className="h2">Fast at fifty thousand.</h2>
          <p className="body mt-5">With 50,000 prompts and one 4&nbsp;MB prompt in the library, on an M4. Swift, AppKit, TextKit&nbsp;2 and SQLite with FTS5. No dependencies.</p>
          <table className="mt-10 w-full text-left">
            <tbody className="divide-y divide-white/[0.07] border-y border-white/[0.07]">
              {BENCH.map(([what, n, unit]) => (
                <tr key={what}>
                  <th scope="row" className="py-4 font-normal text-slate text-[0.98rem]">{what}</th>
                  <td className="py-4 text-right font-serif text-[1.9rem] leading-none tnum tracking-[-0.02em]">
                    {n}<span className="ml-1 text-[0.95rem] text-slate font-sans tracking-normal">{unit}</span>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
          <p className="mt-4 text-[0.8rem] text-ash">Check it on your Mac: <span className="mono text-slate inline-block">swift run -c release iterum-bench</span></p>
        </Reveal>
        <Reveal delay={0.08}>
          <h2 className="h2">Yours, on your Mac.</h2>
          <p className="body mt-5">
            Your library is one SQLite file and a folder of attachments in <span className="text-ink wrap-anywhere">~/Library/Application&nbsp;Support/Iterum</span>. There is no account and no telemetry, and Iterum makes no network calls.
          </p>
          <ul className="mt-10 space-y-0 divide-y divide-white/[0.07] border-y border-white/[0.07] text-[0.98rem]">
            {[
              ["Export", "everything to Markdown, any time"],
              ["Sync", "by pointing ITERUM_HOME at a synced folder"],
              ["Read", "every line: MIT licensed, on GitHub"],
            ].map(([k, v]) => (
              <li key={k} className="flex gap-6 py-4">
                <span className="w-16 shrink-0 text-ink">{k}</span>
                <span className="text-slate">{v}</span>
              </li>
            ))}
          </ul>
        </Reveal>
      </div>
    </section>
  );
}

/* ------------------------------------------------------------------ close */

function Close() {
  return (
    <section className="relative isolate overflow-hidden py-28 sm:py-40 border-t border-white/[0.06]">
      <div className="absolute inset-0 -z-10 bg-[radial-gradient(70%_80%_at_50%_100%,#3a0d18_0%,#1a1211_55%,#161514_100%)]" />
      <div className="mx-auto max-w-[77.5rem] px-5 sm:px-8 flex flex-col items-center text-center">
        <Reveal className="flex items-center gap-6 sm:gap-10">
          <RepeatSign className="h-24 sm:h-36 w-auto text-ink" />
          <RepeatSign end className="h-24 sm:h-36 w-auto text-ink" />
        </Reveal>
        <Reveal delay={0.08}>
          <h2 className="display mt-12 !text-[clamp(2.75rem,6vw,5rem)]">Play it again.</h2>
          <p className="mt-5 font-serif italic text-slate text-[1.15rem]">iterum, Latin: again.</p>
        </Reveal>
        <Reveal delay={0.16} className="mt-12 flex flex-col items-center gap-5">
          <DownloadButton />
          <p className="text-[0.82rem] text-slate max-w-[52ch] leading-relaxed">
            Free, MIT licensed. macOS 26 on Apple silicon or Intel.{" "}
            <a href={RELEASES} className="text-ink">Release notes</a>
            <br />
            This build isn't notarized yet: on first launch, click Open Anyway in System Settings ▸ Privacy &amp; Security.
          </p>
        </Reveal>
      </div>
    </section>
  );
}

function Footer() {
  return (
    <footer className="border-t border-white/[0.06]">
      <div className="mx-auto max-w-[77.5rem] px-5 sm:px-8 min-h-20 py-4 flex flex-wrap items-center gap-x-3 gap-y-1 text-[0.82rem] text-ash">
        <Mark className="size-5" />
        <span>Iterum</span>
        <span className="sm:ml-auto flex items-center gap-5 sm:gap-6 max-sm:basis-full [&>a]:py-2.5">
          <a href={REPO} className="no-underline hover:text-ink transition-colors">GitHub</a>
          <a href={RELEASES} className="no-underline hover:text-ink transition-colors">Releases</a>
          <a href={`${REPO}/blob/main/LICENSE`} className="no-underline hover:text-ink transition-colors">MIT License</a>
        </span>
      </div>
    </footer>
  );
}
