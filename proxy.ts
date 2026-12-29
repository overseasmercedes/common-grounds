
import { createServerClient } from "@supabase/ssr";

import {
  NextResponse,
  type NextRequest,
} from "next/server";


// --------------------------------------------------
// PROTECT APPLICATION ROUTES
// --------------------------------------------------

export async function proxy(request: NextRequest) {

  let supabaseResponse = NextResponse.next({
    request,
  });


  // --------------------------------------------------
  // CONNECT TO SUPABASE
  // --------------------------------------------------

  const supabase = createServerClient(

    process.env.NEXT_PUBLIC_SUPABASE_URL!,

    process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY!,

    {

      cookies: {

        getAll() {

          return request.cookies.getAll();

        },

        setAll(cookiesToSet) {

          cookiesToSet.forEach(({ name, value }) =>

            request.cookies.set(name, value)

          );


          supabaseResponse = NextResponse.next({
            request,
          });


          cookiesToSet.forEach(

            ({ name, value, options }) =>

              supabaseResponse.cookies.set(
                name,
                value,
                options
              )

          );

        },

      },

    }

  );



  // --------------------------------------------------
  // CREATE A REDIRECT HELPER
  // --------------------------------------------------

  // Redirect users while preserving authentication cookies.

  function redirectTo(path: string) {

    const url = request.nextUrl.clone();

    url.pathname = path;

    url.search = "";


    const redirectResponse =
      NextResponse.redirect(url);


    supabaseResponse.cookies.getAll().forEach(

      (cookie) =>
        redirectResponse.cookies.set(cookie)

    );


    return redirectResponse;

  }



  // --------------------------------------------------
  // HANDLE DATABASE CONNECTION ERRORS
  // --------------------------------------------------

  function unavailable(message: string) {

    const response = new NextResponse(message, {

      status: 503,

    });


    supabaseResponse.cookies.getAll().forEach(

      (cookie) => response.cookies.set(cookie)

    );


    return response;

  }



  // --------------------------------------------------
  // CHECK AUTHENTICATION
  // --------------------------------------------------

  const {

    data: { user },

  } = await supabase.auth.getUser();


  const pathname = request.nextUrl.pathname;


  const isAuthPage =

    pathname === "/login" ||

    pathname === "/register";



  // Allow authentication callback routes.

  if (pathname.startsWith("/auth/")) {

    return supabaseResponse;

  }



  // Require users to sign in.

  if (!user) {

    if (isAuthPage) {

      return supabaseResponse;

    }

    return redirectTo("/login");

  }



  // --------------------------------------------------
  // CHECK PROFILE COMPLETION
  // --------------------------------------------------

  const {

    data: profile,

    error: profileError,

  } = await supabase

    .from("profiles")

    .select("id")

    .eq("id", user.id)

    .maybeSingle();



  // Handle profile lookup errors.

  if (profileError) {

    console.error(

      "Profile check failed:",

      profileError.message

    );


    return unavailable(

      "Unable to check your profile. Please try again."

    );

  }



  // Require users to complete their profile.

  if (!profile) {

    if (pathname === "/setup-profile") {

      return supabaseResponse;

    }

    return redirectTo("/setup-profile");

  }



  // --------------------------------------------------
  // ALLOW ACCOUNT AND RESIDENCY MANAGEMENT
  // --------------------------------------------------

  // These pages do not require active verification.
  // Residents must be able to renew expired memberships.

  const onboardingPages = [

    "/profile",

    "/find-community",

    "/join-community",

    "/renew-residency",

  ];


  if (onboardingPages.includes(pathname)) {

    return supabaseResponse;

  }



  // --------------------------------------------------
  // CHECK ACTIVE COMMUNITY MEMBERSHIP
  // --------------------------------------------------

  const {

    data: memberships,

    error: membershipError,

  } = await supabase.rpc(

    "get_my_communities"

  );



  // Handle membership lookup errors.

  if (membershipError) {

    console.error(

      "Membership check failed:",

      membershipError.message

    );


    return unavailable(

      "Unable to verify community access. Please try again."

    );

  }



  // Determine whether the resident has active verification.

  const hasVerifiedMembership =

    Array.isArray(memberships) &&

    memberships.length > 0;



  // Restrict private community pages.

  if (!hasVerifiedMembership) {

    return redirectTo("/profile");

  }



  // Redirect verified users away from onboarding pages
  // they have already completed.

  if (

    isAuthPage ||

    pathname === "/setup-profile"

  ) {

    return redirectTo("/");

  }



  // Allow access to the requested page.

  return supabaseResponse;

}



// --------------------------------------------------
// DEFINE WHICH ROUTES REQUIRE PROTECTION
// --------------------------------------------------

export const config = {

  matcher: [

    "/((?!_next/static|_next/image|favicon.ico|.*\\.(?:svg|png|jpg|jpeg|gif|webp)$).*)",

  ],

};
