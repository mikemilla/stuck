import type { Metadata } from "next";
import "./globals.css";

export const metadata: Metadata = {
  title: "Stuck — floating sticky notes for macOS",
  description:
    "Stuck is a tiny macOS menu bar app for sticky notes that float above your windows, on the Space where you create them.",
  openGraph: {
    title: "Stuck — floating sticky notes for macOS",
    description:
      "Sticky notes that float above your windows. Lives in the menu bar. Free.",
    type: "website",
  },
};

export default function RootLayout({
  children,
}: {
  children: React.ReactNode;
}) {
  return (
    <html lang="en">
      <body>{children}</body>
    </html>
  );
}
