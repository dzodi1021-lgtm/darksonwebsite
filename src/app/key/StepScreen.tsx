import styles from "./key-ui.module.css";
import { CopyKey } from "./CopyKey";

interface Props {
  title: string;
  lede?: string;
  // 0 = not started, 1 = halfway, 2 = unlocked
  progress: 0 | 1 | 2;
  button?: { href: string; text: string; accent?: boolean } | null;
  keyValue?: string | null;
  showGuide?: boolean;
}

function Segments({ progress }: { progress: 0 | 1 | 2 }) {
  const state = (i: number) => {
    if (progress > i) return styles.done;
    if (progress === i) return styles.current;
    return "";
  };
  return (
    <div className={styles.steps}>
      <div className={`${styles.seg} ${state(0)}`}>
        <div className={styles.segFill} />
      </div>
      <div className={`${styles.seg} ${state(1)}`}>
        <div className={styles.segFill} />
      </div>
      <div className={`${styles.seg} ${progress >= 2 ? styles.done : ""}`}>
        <div className={styles.segFill} />
      </div>
    </div>
  );
}

export function StepScreen({
  title,
  lede,
  progress,
  button,
  keyValue,
  showGuide,
}: Props) {
  return (
    <div>
      <h1 className={styles.title}>{title}</h1>
      {lede ? <p className={styles.lede}>{lede}</p> : null}

      <Segments progress={progress} />

      {showGuide ? (
        <ul className={styles.guide}>
          <li>
            <span className={styles.gi}>01</span>
            <span>
              Tap the button — it sends you to <b>work.ink</b> to verify.
            </span>
          </li>
          <li>
            <span className={styles.gi}>02</span>
            <span>Finish it and you land back here automatically.</span>
          </li>
          <li>
            <span className={styles.gi}>03</span>
            <span>Two short steps and your key is ready.</span>
          </li>
        </ul>
      ) : null}

      {button ? (
        <a
          className={`${styles.btn} ${button.accent ? styles.btnAccent : ""}`}
          href={button.href}
        >
          {button.text}
        </a>
      ) : null}

      {keyValue ? (
        <div className={styles.keyCard}>
          <div className={styles.keyTop}>
            <span className={styles.keyTag}>Your key</span>
            <CopyKey value={keyValue} />
          </div>
          <div className={styles.keyValue}>{keyValue}</div>
          <p className={styles.note}>
            Paste it into the script. It locks to your device the first time
            you use it.
          </p>
        </div>
      ) : null}
    </div>
  );
}

export function BypassScreen() {
  return (
    <div className={styles.blocked}>
      <span className={styles.blockedTag}>Verification failed</span>
      <h1 className={styles.title}>Something didn&apos;t check out</h1>
      <p className={styles.lede}>
        We couldn&apos;t confirm you finished the steps on this device. Start
        over and let each step load fully before moving on.
      </p>
      <a className={styles.btn} href="/key?step=0">
        Start over
      </a>
    </div>
  );
}
