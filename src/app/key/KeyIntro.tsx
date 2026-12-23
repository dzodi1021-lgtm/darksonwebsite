"use client";

import { useEffect, useState } from "react";
import styles from "./key-ui.module.css";

const LOGO = "https://i.postimg.cc/RVqqZZvX/astraxbg.png";

/**
 * Plays once when the key entry page loads: the logo scales in over a
 * pulsing ring, holds, then the overlay fades to reveal the page. The
 * rings are pure CSS so the motion is visible even before the image loads.
 */
export function KeyIntro() {
  const [stage, setStage] = useState<"play" | "out" | "gone">("play");

  useEffect(() => {
    const t1 = setTimeout(() => setStage("out"), 2200);
    const t2 = setTimeout(() => setStage("gone"), 2850);
    return () => {
      clearTimeout(t1);
      clearTimeout(t2);
    };
  }, []);

  if (stage === "gone") return null;

  return (
    <div className={`${styles.intro} ${stage === "out" ? styles.out : ""}`} aria-hidden="true">
      <div className={styles.introStage}>
        <span className={styles.introRing} />
        <span className={`${styles.introRing} ${styles.r2}`} />
        {/* eslint-disable-next-line @next/next/no-img-element */}
        <img src={LOGO} alt="" className={styles.introMark} draggable={false} />
      </div>
    </div>
  );
}
