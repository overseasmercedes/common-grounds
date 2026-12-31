
"use client";

import { Suspense } from "react";
import { usePathname } from "next/navigation";
import Navigation from "./Navigation";


// ==========================================
// 1. PROVIDE A SUSPENSE BOUNDARY
// ==========================================

// Allow Next.js to wait for URL information
// before rendering the appropriate layout.

export default function AppLayout({
  children,
}: {
  children: React.ReactNode;
}) {

  return (

    <Suspense fallback={

      <div className="min-h-screen bg-stone-50" />

    }>

      <AppLayoutContent>

        {children}

      </AppLayoutContent>

    </Suspense>

  );

}


// ==========================================
// 2. DETERMINE THE CURRENT PAGE
// ==========================================

function AppLayoutContent({
  children,
}: {
  children: React.ReactNode;
}) {

  const pathname = usePathname();


  // These pages do not display
  // the main navigation menu.

  const standalonePages = [

    "/login",
    "/register",
    "/setup-profile",
    "/find-community",
    "/join-community",
    "/renew-residency",

  ];


  // ==========================================
  // 3. DISPLAY STANDALONE PAGES
  // ==========================================

  if (standalonePages.includes(pathname)) {

    return <>{children}</>;

  }


  // ==========================================
  // 4. DISPLAY THE MAIN APPLICATION
  // ==========================================

  return (

    <>

      <Navigation />

      <div className="min-h-screen pb-20 md:ml-60 md:pb-0">

        {children}

      </div>

    </>

  );

}
