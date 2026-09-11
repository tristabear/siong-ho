import type { Metadata, Viewport } from "next";
import { Geist_Mono } from "next/font/google";
import localFont from "next/font/local";
import "./globals.css";

// jf open 粉圓 - a Traditional Chinese face with Latin glyphs of its own,
// so the interface and the captions are set in one typeface rather than
// falling back to a system font for the Chinese.
const openHuninn = localFont({
  src: "./fonts/jf-openhuninn-2.1.woff2",
  variable: "--font-huninn",
  weight: "400",
  display: "swap",
});

// Kept only for timestamps and counts, where tabular digits matter.
const geistMono = Geist_Mono({ variable: "--font-geist-mono", subsets: ["latin"] });

export const metadata: Metadata = {
  title: "上好 Siōng-hó",
  description: "保留原始逐字時間軸的字幕編輯工具，可匯出標準 SRT。",
};

export const viewport: Viewport = {
  width: "device-width",
  initialScale: 1,
  maximumScale: 1,
  themeColor: [
    { media: "(prefers-color-scheme: light)", color: "#fbfbfa" },
    { media: "(prefers-color-scheme: dark)", color: "#191918" },
  ],
};

export default function RootLayout({ children }: LayoutProps<"/">) {
  return (
    <html lang="zh-Hant-TW" className={`${openHuninn.variable} ${geistMono.variable}`}>
      <body>{children}</body>
    </html>
  );
}
