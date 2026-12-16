// ==========================================================================
// Name: Anay A. Joshi
// Date: December 15, 2026
// Course: MGT 4074 Fintech & Crypto Tokens (Prof. Pauline Liang), Final Project
// File: layout.tsx
// ==========================================================================
import "./globals.css";
import type { ReactNode } from "react";

export const metadata = {
  title: "PLIMSOLL Dashboard · Margin That Doesn't Panic",
  description: "Wallet-connected dashboard for the PLIMSOLL margin and settlement engine on Ethereum Sepolia",
};

export default function RootLayout({ children }: { children: ReactNode }) {
  return (
    <html lang="en">
      <body>{children}</body>
    </html>
  );
}
