import type { ReactNode } from "react";
import styles from "./key-ui.module.css";
import { KeyIntro } from "./KeyIntro";

const DISCORD_INVITE =
  process.env.NEXT_PUBLIC_DISCORD_INVITE || "https://discord.gg/teh6H7q3v6";
const LOGO = "https://i.postimg.cc/RVqqZZvX/astraxbg.png";

export function Shell({
  intro = false,
  children,
}: {
  intro?: boolean;
  children: ReactNode;
}) {
  return (
    <div className={styles.wrap}>
      {intro ? <KeyIntro /> : null}
      <div className={`${styles.column} ${styles.reveal}`}>
        <div className={styles.head}>
          {/* eslint-disable-next-line @next/next/no-img-element */}
          <img src={LOGO} alt="Astra X" className={styles.mark} />
          <span className={styles.wordmark}>
            astra&nbsp;<b>x</b>
          </span>
        </div>

        {children}

        <div className={styles.foot}>
          Stuck?{" "}
          <a href={DISCORD_INVITE} target="_blank" rel="noopener noreferrer">
            join the Discord
          </a>
          .
        </div>
      </div>
    </div>
  );
}
