
"use client";

// Import the tools needed for our renewal page.

import {
  Suspense,
  useEffect,
  useState,
} from "react";

import {
  useRouter,
  useSearchParams,
} from "next/navigation";

import Link from "next/link";

import { createClient } from "@/lib/supabase/client";

import type {
  LeaseType,
} from "@/lib/community/membership";


// --------------------------------------------------
// DEFINE RENEWABLE RESIDENCY INFORMATION
// --------------------------------------------------

type RenewableResidency = {

  residency_id: string;
  community_id: string;
  community_name: string;
  unit_number: string;

  lease_type: LeaseType;
  lease_start_date: string;
  lease_end_date: string | null;

  verified_at: string;
  last_confirmed_at: string | null;
  verification_expires_at: string;

  renewal_opens_at: string;
  is_expired: boolean;
  can_renew: boolean;

};


// --------------------------------------------------
// FORMAT VERIFICATION DATES
// --------------------------------------------------

function formatDate(value: string) {

  return new Date(value).toLocaleDateString(

    "en-US",

    {

      month: "long",
      day: "numeric",
      year: "numeric",
      timeZone: "UTC",

    }

  );

}


// --------------------------------------------------
// CREATE THE RENEWAL FORM
// --------------------------------------------------

function RenewResidencyForm() {

  const router = useRouter();

  const searchParams = useSearchParams();


  // Identify which residency the user wants to renew.

  const residencyId = searchParams.get("residency");


  // Store the existing residency information.

  const [residency, setResidency] =
    useState<RenewableResidency | null>(null);


  // Store the updated lease information.

  const [leaseType, setLeaseType] =
    useState<LeaseType>("fixed_term");

  const [leaseStart, setLeaseStart] =
    useState("");

  const [leaseEnd, setLeaseEnd] =
    useState("");


  // Track occupancy confirmation.

  const [confirmed, setConfirmed] =
    useState(false);


  // Track loading, submission and errors.

  const [loading, setLoading] =
    useState(true);

  const [submitting, setSubmitting] =
    useState(false);

  const [error, setError] =
    useState("");


  // Store the successful renewal expiration.

  const [newExpiration, setNewExpiration] =
    useState<string | null>(null);


  // Use UTC to match our database validation.

  const today =
    new Date().toISOString().slice(0, 10);




  // --------------------------------------------------
  // LOAD THE RESIDENT'S RENEWAL INFORMATION
  // --------------------------------------------------

  useEffect(() => {

    let cancelled = false;


    async function loadResidency() {

      setLoading(true);

      setError("");

      setResidency(null);

      setConfirmed(false);

      setNewExpiration(null);


      try {

        const supabase = createClient();


        // Retrieve the signed-in resident's eligible records.

        const { data, error: loadError } =
          await supabase.rpc(

            "get_my_renewable_residencies"

          );


        if (loadError) {

          throw new Error(
            "Unable to retrieve your residency information."
          );

        }


        const residencies =
          (data ?? []) as RenewableResidency[];


        // Find the requested residency.
        // If no ID is supplied, use the only available record.

        const selected = residencyId

          ? residencies.find(
              (item) =>
                item.residency_id === residencyId
            )

          : residencies.length === 1

            ? residencies[0]

            : undefined;


        if (!selected) {

          throw new Error(

            "No matching residency was found. Please return to your profile."

          );

        }


        if (cancelled) return;


        // Populate the form with existing lease information.

        setResidency(selected);

        setLeaseType(selected.lease_type);

        setLeaseStart(selected.lease_start_date);

        setLeaseEnd(selected.lease_end_date ?? "");


      } catch (err) {

        if (!cancelled) {

          setError(

            err instanceof Error

              ? err.message

              : "Unable to load residency information."

          );

        }

      } finally {

        if (!cancelled) {

          setLoading(false);

        }

      }

    }


    loadResidency();


    // Prevent updates after leaving the page.

    return () => {

      cancelled = true;

    };

  }, [residencyId]);




  // --------------------------------------------------
  // HANDLE LEASE TYPE CHANGES
  // --------------------------------------------------

  function changeLeaseType(value: LeaseType) {

    setLeaseType(value);

    setConfirmed(false);


    // Month-to-month leases have no fixed end date.

    if (value === "month_to_month") {

      setLeaseEnd("");

    }

  }




  // --------------------------------------------------
  // SUBMIT THE RESIDENCY RENEWAL
  // --------------------------------------------------

  async function handleSubmit(
    event: React.FormEvent<HTMLFormElement>
  ) {

    event.preventDefault();

    setError("");


    // Prevent duplicate submissions.

    if (submitting || newExpiration) return;


    // Confirm that renewal is available.

    if (!residency || !residency.can_renew) {

      setError(
        "Your residency is not currently eligible for renewal."
      );

      return;

    }


    // Require a lease start date.

    if (!leaseStart) {

      setError("Please enter your lease start date.");

      return;

    }


    // The lease must have already started.

    if (leaseStart > today) {

      setError(
        "Your lease start date cannot be in the future."
      );

      return;

    }


    // Validate fixed-term lease information.

    if (leaseType === "fixed_term") {

      if (!leaseEnd) {

        setError("Please enter your lease end date.");

        return;

      }

      if (leaseEnd < leaseStart) {

        setError(
          "Your lease end date cannot precede your start date."
        );

        return;

      }

      if (leaseEnd < today) {

        setError(
          "Please enter a lease that has not expired."
        );

        return;

      }

    }


    // Require explicit occupancy confirmation.

    if (!confirmed) {

      setError(
        "Please confirm that you still live in this apartment."
      );

      return;

    }


    setSubmitting(true);


    try {

      const supabase = createClient();


      // Submit the renewal through our secure database function.

      const { data, error: renewalError } =
        await supabase.rpc(

          "renew_my_residency",

          {

            p_residency_id:
              residency.residency_id,

            p_lease_type:
              leaseType,

            p_lease_start_date:
              leaseStart,

            p_lease_end_date:

              leaseType === "fixed_term"

                ? leaseEnd

                : null,

            p_confirm_occupancy:
              confirmed,

          }

        );


      // Display safe validation errors from our database.

      if (renewalError) {

        if (renewalError.code === "P0001") {

          throw new Error(renewalError.message);

        }

        throw new Error(
          "Unable to renew your residency. Please try again."
        );

      }


      // Store the new verification expiration.

      if (typeof data !== "string") {

        throw new Error(
          "Unable to confirm your renewal. Please check your profile."
        );

      }

      setNewExpiration(data);


    } catch (err) {

      setError(

        err instanceof Error

          ? err.message

          : "Unable to renew your residency."

      );

    } finally {

      setSubmitting(false);

    }

  }




  // --------------------------------------------------
  // RETURN TO THE PROFILE
  // --------------------------------------------------

  function returnToProfile() {

    router.replace("/profile");

    router.refresh();

  }




  // --------------------------------------------------
  // DISPLAY THE PAGE
  // --------------------------------------------------

  return (

    <main className="flex min-h-screen items-start justify-center bg-slate-50 px-4 py-10">

      <div className="w-full max-w-lg rounded-2xl border border-slate-200 bg-white p-6 shadow-sm sm:p-8">


        {/* Return to profile */}

        <Link
          href="/profile"
          className="text-sm font-medium text-slate-500 hover:text-teal-700"
        >

          ← Back to profile

        </Link>


        {/* Page heading */}

        <h1 className="mt-6 text-2xl font-bold text-teal-800">

          Renew your residency

        </h1>

        <p className="mt-2 text-sm leading-relaxed text-slate-500">

          Confirm that you still live in your community.

        </p>



        {/* Loading state */}

        {loading && (

          <p className="mt-6 text-sm text-slate-500">

            Loading residency information...

          </p>

        )}



        {/* Error message */}

        {error && (

          <div
            role="alert"
            className="mt-6 rounded-xl bg-red-50 p-4 text-sm text-red-700"
          >

            {error}

          </div>

        )}



        {/* Successful renewal */}

        {newExpiration && (

          <div className="mt-6 space-y-5">

            <div className="rounded-xl bg-teal-50 p-5">

              <h2 className="font-semibold text-teal-900">

                Residency renewed!

              </h2>

              <p className="mt-2 text-sm text-teal-800">

                Your residency verification has been
                successfully renewed.

              </p>

              <p className="mt-4 text-sm text-teal-700">

                New verification expiration

              </p>

              <p className="mt-1 text-xl font-semibold text-teal-900">

                {formatDate(newExpiration)}

              </p>

            </div>

            <button
              type="button"
              onClick={returnToProfile}
              className="w-full rounded-xl bg-teal-700 px-4 py-3 text-sm font-medium text-white hover:bg-teal-800"
            >

              Return to profile

            </button>

          </div>

        )}



        {/* Existing residency information */}

        {!loading && residency && !newExpiration && (

          <div className="mt-6 space-y-6">

            <div className="rounded-xl bg-teal-50 p-4">

              <h2 className="font-semibold text-teal-900">

                {residency.community_name}

              </h2>

              <p className="mt-1 text-sm text-teal-800">

                Apartment {residency.unit_number}

              </p>

              <div className="mt-4 border-t border-teal-200 pt-3">

                <p className="text-xs text-teal-700">

                  Verification expiration

                </p>

                <p className="mt-1 font-medium text-teal-900">

                  {formatDate(
                    residency.verification_expires_at
                  )}

                </p>

              </div>

            </div>



            {/* Renewal window has not opened */}

            {!residency.can_renew && (

              <div className="rounded-xl bg-slate-50 p-4">

                <h3 className="font-medium text-slate-800">

                  Renewal is not available yet

                </h3>

                <p className="mt-2 text-sm text-slate-600">

                  Your renewal window opens on{" "}

                  {formatDate(
                    residency.renewal_opens_at
                  )}.

                </p>

                <p className="mt-2 text-sm text-slate-500">

                  Your current community access remains active.

                </p>

              </div>

            )}



            {/* Renewal form */}

            {residency.can_renew && (

              <form
                onSubmit={handleSubmit}
                className="space-y-5"
              >

                {/* Expired residency notice */}

                {residency.is_expired && (

                  <div className="rounded-xl bg-amber-50 p-4 text-sm leading-relaxed text-amber-900">

                    Your residency verification has expired.
                    Complete your renewal to restore
                    community access.

                  </div>

                )}


                <h3 className="font-semibold text-slate-900">

                  Current lease information

                </h3>


                {/* Lease type selection */}

                <fieldset className="space-y-3">

                  <legend className="mb-2 text-sm font-medium text-slate-700">

                    Lease type

                  </legend>

                  <label className="flex items-center gap-3 rounded-xl border border-slate-200 p-3 text-sm text-slate-700">

                    <input
                      type="radio"
                      name="leaseType"
                      checked={leaseType === "fixed_term"}
                      onChange={() =>
                        changeLeaseType("fixed_term")
                      }
                      disabled={submitting}
                      className="accent-teal-700"
                    />

                    Fixed-term lease

                  </label>

                  <label className="flex items-center gap-3 rounded-xl border border-slate-200 p-3 text-sm text-slate-700">

                    <input
                      type="radio"
                      name="leaseType"
                      checked={leaseType === "month_to_month"}
                      onChange={() =>
                        changeLeaseType("month_to_month")
                      }
                      disabled={submitting}
                      className="accent-teal-700"
                    />

                    Month-to-month

                  </label>

                </fieldset>


                {/* Lease start date */}

                <div>

                  <label
                    htmlFor="leaseStart"
                    className="mb-2 block text-sm font-medium text-slate-700"
                  >

                    Lease start date

                  </label>

                  <input
                    id="leaseStart"
                    type="date"
                    value={leaseStart}
                    max={today}
                    required
                    disabled={submitting}
                    onChange={(event) => {

                      setLeaseStart(event.target.value);

                      setConfirmed(false);

                    }}
                    className="w-full rounded-xl border border-slate-300 px-4 py-3 text-sm text-slate-900 focus:border-teal-600 focus:outline-none"
                  />

                </div>


                {/* Lease end date for fixed-term leases */}

                {leaseType === "fixed_term" && (

                  <div>

                    <label
                      htmlFor="leaseEnd"
                      className="mb-2 block text-sm font-medium text-slate-700"
                    >

                      Lease end date

                    </label>

                    <input
                      id="leaseEnd"
                      type="date"
                      value={leaseEnd}
                      min={today}
                      required
                      disabled={submitting}
                      onChange={(event) => {

                        setLeaseEnd(event.target.value);

                        setConfirmed(false);

                      }}
                      className="w-full rounded-xl border border-slate-300 px-4 py-3 text-sm text-slate-900 focus:border-teal-600 focus:outline-none"
                    />

                  </div>

                )}


                {/* Occupancy confirmation */}

                <label className="flex items-start gap-3 rounded-xl bg-slate-50 p-4">

                  <input
                    type="checkbox"
                    checked={confirmed}
                    disabled={submitting}
                    onChange={(event) =>
                      setConfirmed(event.target.checked)
                    }
                    className="mt-1 h-4 w-4 shrink-0 accent-teal-700"
                  />

                  <span className="text-sm leading-relaxed text-slate-700">

                    I confirm that I currently live in this
                    apartment and that my lease information
                    is accurate.

                  </span>

                </label>


                {/* Submit renewal */}

                <button
                  type="submit"
                  disabled={!confirmed || submitting}
                  className="w-full rounded-xl bg-teal-700 px-4 py-3 text-sm font-medium text-white hover:bg-teal-800 disabled:cursor-not-allowed disabled:bg-slate-300"
                >

                  {submitting

                    ? "Renewing residency..."

                    : "Confirm and renew residency"}

                </button>


                {/* Privacy notice */}

                <p className="text-xs leading-relaxed text-slate-500">

                  Your lease information is private and
                  will not be displayed to other residents.

                </p>

              </form>

            )}

          </div>

        )}

      </div>

    </main>

  );

}




// --------------------------------------------------
// EXPORT THE RENEWAL PAGE
// --------------------------------------------------

// Suspense allows Next.js to load URL search parameters.

export default function RenewResidencyPage() {

  return (

    <Suspense
      fallback={

        <div className="p-8 text-center text-sm text-slate-500">

          Loading renewal page...

        </div>

      }
    >

      <RenewResidencyForm />

    </Suspense>

  );

}

