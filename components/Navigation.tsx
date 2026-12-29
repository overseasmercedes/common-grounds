
"use client";

// Tools for storing information and loading data.
import { useState, useEffect } from "react";

// Allows us to create navigation links.
import Link from "next/link";

// Identifies the page currently being viewed.
import { usePathname } from "next/navigation";

// Import our reusable community membership functions.
import {
  getMyPrimaryCommunity,
  type CommunityMembership,
} from "@/lib/community/membership";

// --------------------------------------------------
// DEFINE NAVIGATION ITEMS
// --------------------------------------------------

// Store the pages available in our navigation.

const navigationItems = [
  {
    name: "Home",
    href: "/",
    icon: "home",
  },
  {
    name: "Clubs",
    href: "/clubs",
    icon: "clubs",
  },
  {
    name: "Marketplace",
    href: "/marketplace",
    icon: "marketplace",
  },
  {
    name: "Messages",
    href: "/messages",
    icon: "messages",
  },
  {
    name: "Profile",
    href: "/profile",
    icon: "profile",
  },
];

// --------------------------------------------------
// NAVIGATION ICONS
// --------------------------------------------------

// Display a different icon for each navigation item.

function NavigationIcon({ name }: { name: string }) {

  return (
    <svg
      xmlns="http://www.w3.org/2000/svg"
      width="22"
      height="22"
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      strokeWidth="1.7"
      strokeLinecap="round"
      strokeLinejoin="round"
      aria-hidden="true"
    >

      {/* Home icon */}
      {name === "home" && (
        <>
          <path d="m3 10 9-7 9 7" />
          <path d="M5 9v12h14V9" />
          <path d="M9 21v-8h6v8" />
        </>
      )}

      {/* Clubs icon */}
      {name === "clubs" && (
        <>
          <circle cx="9" cy="7" r="3" />
          <path d="M3 21v-3a6 6 0 0 1 12 0v3" />
          <path d="M16 4a3 3 0 0 1 0 6" />
          <path d="M18 14a5 5 0 0 1 3 5v2" />
        </>
      )}

      {/* Marketplace icon */}
      {name === "marketplace" && (
        <>
          <path d="M4 8h16l1 13H3L4 8Z" />
          <path d="M8 9V6a4 4 0 0 1 8 0v3" />
        </>
      )}

      {/* Messages icon */}
      {name === "messages" && (
        <path d="M21 11.5a9 9 0 0 1-9 9
          10 10 0 0 1-4-.8L3 21l1.3-4.7
          A9 9 0 1 1 21 11.5Z" />
      )}

      {/* Profile icon */}
      {name === "profile" && (
        <>
          <circle cx="12" cy="7" r="4" />
          <path d="M4 21v-2a8 8 0 0 1 16 0v2" />
        </>
      )}

    </svg>
  );
}

// --------------------------------------------------
// MAIN NAVIGATION COMPONENT
// --------------------------------------------------

export default function Navigation() {

  // Identify the page currently being viewed.
  const pathname = usePathname();

  // Store the resident's verified community.
  const [community, setCommunity] =
    useState<CommunityMembership | null>(null);

  // Track whether membership information is loading.
  const [loading, setLoading] = useState(true);

  // Track whether membership retrieval failed.
  const [error, setError] = useState(false);

  // --------------------------------------------------
  // LOAD THE RESIDENT'S COMMUNITY
  // --------------------------------------------------

  useEffect(() => {

    // Prevent outdated requests from changing the page.
    let cancelled = false;

    async function loadCommunity() {

      setLoading(true);
      setError(false);
      setCommunity(null);

      try {

        // Retrieve the resident's primary verified community.
        const membership = await getMyPrimaryCommunity();

        // Store the membership if this request is still current.
        if (!cancelled) {
          setCommunity(membership);
        }

      } catch {

        // Display an error if membership cannot be retrieved.
        if (!cancelled) {
          setError(true);
        }

      } finally {

        // Stop displaying the loading message.
        if (!cancelled) {
          setLoading(false);
        }

      }
    }

    loadCommunity();

    // Ignore old requests when navigating away.
    return () => {
      cancelled = true;
    };

  }, [pathname]);

  // --------------------------------------------------
  // CHECK WHICH NAVIGATION ITEM IS ACTIVE
  // --------------------------------------------------

  function isActive(href: string) {

    // Home should only be active on the home page.
    if (href === "/") {
      return pathname === "/";
    }

    // Other pages can also contain subpages.
    return (
      pathname === href ||
      pathname.startsWith(`${href}/`)
    );

  }

  // --------------------------------------------------
  // DISPLAY NAVIGATION
  // --------------------------------------------------

  return (
    <>

      {/* ----------------------------------------- */}
      {/* DESKTOP SIDEBAR                           */}
      {/* ----------------------------------------- */}

      <aside className="fixed inset-y-0 left-0 z-40 hidden w-60 flex-col border-r border-slate-200 bg-white md:flex">

        {/* Common Grounds branding */}
        <div className="border-b border-slate-100 px-6 py-7">

          <Link
            href="/"
            className="text-xl font-bold text-teal-800"
          >
            Common Grounds
          </Link>

          <p className="mt-1 text-xs text-slate-500">
            A little closer to home.
          </p>

        </div>

        {/* --------------------------------------- */}
        {/* CURRENT COMMUNITY                       */}
        {/* --------------------------------------- */}

        <div className="border-b border-slate-100 px-6 py-5">

          <p className="mb-2 text-xs font-semibold uppercase tracking-wider text-slate-400">
            My Community
          </p>

          {/* Display while membership is loading */}
          {loading ? (

            <p className="text-sm text-slate-500">
              Loading community...
            </p>

          ) : error ? (

            /* Display an error if retrieval fails */
            <p className="text-sm text-red-600">
              Community unavailable
            </p>

          ) : community ? (

            /* Display the actual verified community */
            <>

              <p className="break-words text-sm font-semibold text-slate-800">
                {community.community_name}
              </p>

              <div className="mt-2 flex items-center gap-1.5">

                <svg
                  width="15"
                  height="15"
                  viewBox="0 0 24 24"
                  fill="none"
                  stroke="currentColor"
                  strokeWidth="2"
                  strokeLinecap="round"
                  strokeLinejoin="round"
                  className="text-teal-700"
                  aria-hidden="true"
                >
                  <path d="M12 22s8-4 8-11V5l-8-3-8 3v6c0 7 8 11 8 11Z" />
                  <path d="m9 12 2 2 4-4" />
                </svg>

                <span className="text-xs font-medium text-teal-700">
                  Verified resident
                </span>

              </div>

            </>

          ) : (

            /* Display when no verified membership exists */
            <>

              <p className="text-sm text-slate-500">
                No verified community
              </p>

              <Link
                href="/profile"
                className="mt-2 block text-xs font-medium text-teal-800 hover:underline"
              >
                View residency status
              </Link>

            </>

          )}

        </div>

        {/* --------------------------------------- */}
        {/* DESKTOP NAVIGATION LINKS                */}
        {/* --------------------------------------- */}

        <nav
          aria-label="Main navigation"
          className="flex-1 space-y-1 px-3 py-5"
        >

          {navigationItems.map((item) => (

            <Link
              key={item.href}
              href={item.href}
              aria-current={
                isActive(item.href) ? "page" : undefined
              }
              className={`flex items-center gap-3 rounded-lg px-4 py-3 text-sm font-medium transition-colors ${
                isActive(item.href)
                  ? "bg-teal-50 text-teal-800"
                  : "text-slate-600 hover:bg-slate-50 hover:text-teal-800"
              }`}
            >

              <NavigationIcon name={item.icon} />

              {item.name}

            </Link>

          ))}

        </nav>

        {/* Sidebar footer */}
        <div className="border-t border-slate-100 px-6 py-5">

          <p className="text-xs text-slate-400">
            Common Grounds
          </p>

          <p className="mt-1 text-xs text-slate-400">
            Built for neighbors.
          </p>

        </div>

      </aside>

      {/* ----------------------------------------- */}
      {/* MOBILE BOTTOM NAVIGATION                  */}
      {/* ----------------------------------------- */}

      <nav
        aria-label="Mobile navigation"
        className="fixed inset-x-0 bottom-0 z-40 flex border-t border-slate-200 bg-white pb-[env(safe-area-inset-bottom)] md:hidden"
      >

        {navigationItems.map((item) => (

          <Link
            key={item.href}
            href={item.href}
            aria-current={
              isActive(item.href) ? "page" : undefined
            }
            className={`flex flex-1 flex-col items-center justify-center gap-1 py-3 text-[10px] font-medium ${
              isActive(item.href)
                ? "text-teal-800"
                : "text-slate-500"
            }`}
          >

            <NavigationIcon name={item.icon} />

            {item.name}

          </Link>

        ))}

      </nav>

    </>
  );
}
