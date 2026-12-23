"use client";

import { useState } from "react";
import styles from "./key-ui.module.css";

export function CopyKey({ value }: { value: string }) {
  const [copied, setCopied] = useState(false);

  async function copy() {
    try {
      await navigator.clipboard.writeText(value);
    } catch {
      const t = document.createElement("textarea");
      t.value = value;
      document.body.appendChild(t);
      t.select();
      try {
        document.execCommand("copy");
      } catch {
        /* noop */
      }
      document.body.removeChild(t);
    }
    setCopied(true);
    setTimeout(() => setCopied(false), 1400);
  }

  return (
    <button
      type="button"
      className={`${styles.copy} ${copied ? styles.copied : ""}`}
      onClick={copy}
    >
      {copied ? "Copied" : "Copy"}
    </button>
  );
}
