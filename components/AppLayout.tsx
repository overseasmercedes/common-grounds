
"use client";

// Import navigation and route information.

import { usePathname } from "next/navigation";

import Navigation from "./Navigation";


// --------------------------------------------------
// CREATE THE APPLICATION LAYOUT
// --------------------------------------------------

export default function AppLayout({

  children,

}: {

  children: React.ReactNode;

}) {


  // Identify the current page.

  const pathname = usePathname();



  // --------------------------------------------------
  // DEFINE STANDALONE PAGES
  // --------------------------------------------------

  // These pages do not display community navigation.

  const standalonePages = [

    "/login",

    "/register",

    "/setup-profile",

    "/find-community",

    "/join-community",

    "/renew-residency",

  ];



  // Display standalone pages without navigation.

  if (standalonePages.includes(pathname)) {

    return <>{children}</>;

  }



  // --------------------------------------------------
  // DISPLAY THE STANDARD APPLICATION LAYOUT
  // --------------------------------------------------

  // Community pages include desktop and mobile navigation.

  return (

    <>

      <Navigation />

      <div className="min-h-screen pb-20 md:ml-60 md:pb-0">

        {children}

      </div>

    </>

  );

}
