
"use client";

// Import the tools we need.

import { Suspense, useEffect, useState } from "react";
import { useRouter, useSearchParams } from "next/navigation";
import Link from "next/link";
import { createClient } from "@/lib/supabase/client";


// Describe the community information we receive.

type Community = {
  id: string;
  name: string;
  street_address: string;
  city: string;
  state: string;
  postal_code: string;
};


// Define our supported lease types.

type LeaseType = "fixed_term" | "month_to_month";


// Create the residency request form.

function JoinCommunityForm() {

  const router = useRouter();
  const searchParams = useSearchParams();

  // Get the selected community ID from the URL.

  const communityId = searchParams.get("community");


  // Store community information.

  const [community, setCommunity] =
    useState<Community | null>(null);


  // Store the resident's form information.

  const [unitNumber, setUnitNumber] = useState("");

  const [leaseType, setLeaseType] =
    useState<LeaseType>("fixed_term");

  const [leaseStartDate, setLeaseStartDate] =
    useState("");

  const [leaseEndDate, setLeaseEndDate] =
    useState("");


  // Track loading, submission and errors.

  const [loading, setLoading] = useState(true);
  const [submitting, setSubmitting] = useState(false);
  const [submitted, setSubmitted] = useState(false);
  const [error, setError] = useState("");


  // Get today's date in the resident's local time zone.

  const today = new Date();

  const todayDate = [
    today.getFullYear(),
    String(today.getMonth() + 1).padStart(2, "0"),
    String(today.getDate()).padStart(2, "0"),
  ].join("-");


  // --------------------------------------------------
  // LOAD THE SELECTED COMMUNITY
  // --------------------------------------------------

  useEffect(() => {

    async function loadCommunity() {

      if (!communityId) {

        setError("No community was selected.");
        setLoading(false);
        return;

      }

      const supabase = createClient();

      const { data, error } = await supabase
        .from("communities")
        .select(
          "id, name, street_address, city, state, postal_code"
        )
        .eq("id", communityId)
        .eq("is_active", true)
        .maybeSingle();


      if (error || !data) {

        setError("Unable to find this community.");
        setLoading(false);
        return;

      }

      setCommunity(data);
      setLoading(false);

    }

    loadCommunity();

  }, [communityId]);


  // --------------------------------------------------
  // HANDLE LEASE TYPE CHANGES
  // --------------------------------------------------

  function changeLeaseType(value: LeaseType) {

    setLeaseType(value);

    // Remove the end date for month-to-month leases.

    if (value === "month_to_month") {

      setLeaseEndDate("");

    }

    setError("");

  }


  // --------------------------------------------------
  // SUBMIT THE RESIDENCY REQUEST
  // --------------------------------------------------

  async function handleSubmit(
    event: React.FormEvent<HTMLFormElement>
  ) {

    event.preventDefault();

    if (submitting || submitted) return;

    setError("");


    // Make sure a community was selected.

    if (!community) {

      setError("Please select a community.");
      return;

    }


    // Validate the apartment number.

    if (!unitNumber.trim()) {

      setError("Please enter your apartment number.");
      return;

    }

    if (unitNumber.trim().length > 50) {

      setError("Apartment number is too long.");
      return;

    }


    // Validate the lease start date.

    if (!leaseStartDate) {

      setError("Please enter your lease start date.");
      return;

    }

    if (leaseStartDate > todayDate) {

      setError(
        "You can request verification once your lease begins."
      );

      return;

    }


    // Validate fixed-term lease dates.

    if (leaseType === "fixed_term") {

      if (!leaseEndDate) {

        setError("Please enter your lease end date.");
        return;

      }

      if (leaseEndDate < leaseStartDate) {

        setError(
          "Your lease end date cannot be before your start date."
        );

        return;

      }

      if (leaseEndDate < todayDate) {

        setError(
          "Your lease has expired. Please enter your current lease information."
        );

        return;

      }

    }


    // Begin submitting the request.

    setSubmitting(true);

    try {

      const supabase = createClient();


      // Confirm the resident is signed in.

      const {
        data: { user },
        error: authError,
      } = await supabase.auth.getUser();

      if (authError || !user) {

        router.replace("/login");
        return;

      }


      // Save the residency request and lease dates.

      const { error: insertError } = await supabase
        .from("residency_requests")
        .insert({

          user_id: user.id,

          community_id: community.id,

          unit_number: unitNumber.trim(),

          lease_type: leaseType,

          lease_start_date: leaseStartDate,

          lease_end_date:
            leaseType === "fixed_term"
              ? leaseEndDate
              : null,

        });


      // Handle duplicate pending requests.

      if (insertError?.code === "23505") {

        setError(
          "You already have a pending residency request."
        );

        return;

      }


      // Handle other database errors.

      if (insertError) {

        setError(
          "Unable to submit your request. Please try again."
        );

        return;

      }


      // Show the confirmation screen.

      setSubmitted(true);

    } catch {

      setError(
        "Something went wrong. Please try again."
      );

    } finally {

      setSubmitting(false);

    }

  }


  // --------------------------------------------------
  // LOADING SCREEN
  // --------------------------------------------------

  if (loading) {

    return (

      <main className="flex min-h-screen items-center justify-center bg-slate-50">

        <p className="text-slate-500">
          Loading community...
        </p>

      </main>

    );

  }


  // --------------------------------------------------
  // REQUEST CONFIRMATION SCREEN
  // --------------------------------------------------

  if (submitted) {

    return (

      <main className="flex min-h-screen items-center justify-center bg-slate-50 p-6">

        <div className="w-full max-w-md rounded-2xl border border-slate-200 bg-white p-8 text-center shadow-sm">

          <div className="mx-auto mb-5 flex h-16 w-16 items-center justify-center rounded-full bg-teal-50 text-3xl text-teal-700">

            ✓

          </div>

          <h1 className="text-2xl font-semibold text-slate-900">

            Request submitted

          </h1>

          <p className="mt-3 text-sm leading-relaxed text-slate-600">

            Your residency request and lease information
            have been submitted for review.

          </p>

          <p className="mt-3 text-sm text-slate-500">

            You will receive community access once your
            residency has been approved.

          </p>

          <Link
            href="/profile"
            className="mt-6 block rounded-xl bg-teal-700 px-4 py-3 font-medium text-white hover:bg-teal-800"
          >

            Return to profile

          </Link>

        </div>

      </main>

    );

  }


  // --------------------------------------------------
  // COMMUNITY NOT FOUND SCREEN
  // --------------------------------------------------

  if (!community) {

    return (

      <main className="flex min-h-screen items-center justify-center bg-slate-50 p-6">

        <div className="w-full max-w-md rounded-2xl border border-slate-200 bg-white p-8 text-center">

          <p className="text-red-600">

            {error}

          </p>

          <Link
            href="/find-community"
            className="mt-5 block font-medium text-teal-700"
          >

            Back to community search

          </Link>

        </div>

      </main>

    );

  }


  // --------------------------------------------------
  // MAIN RESIDENCY REQUEST FORM
  // --------------------------------------------------

  return (

    <main className="flex min-h-screen items-center justify-center bg-slate-50 p-6">

      <div className="w-full max-w-lg rounded-2xl border border-slate-200 bg-white p-8 shadow-sm">


        {/* Page heading */}

        <h1 className="text-2xl font-semibold text-teal-800">

          Join your community

        </h1>

        <p className="mt-2 text-sm text-slate-500">

          Tell us a little about your residency.

        </p>


        {/* Selected community */}

        <div className="mt-6 rounded-xl border border-teal-100 bg-teal-50 p-4">

          <h2 className="font-semibold text-teal-900">

            {community.name}

          </h2>

          <p className="mt-1 text-sm text-slate-600">

            {community.street_address}

          </p>

          <p className="text-sm text-slate-600">

            {community.city}, {community.state}{" "}
            {community.postal_code}

          </p>

        </div>


        <form
          onSubmit={handleSubmit}
          className="mt-6 space-y-5"
        >


          {/* Apartment number */}

          <div>

            <label
              htmlFor="unitNumber"
              className="mb-2 block text-sm font-medium text-slate-700"
            >

              Apartment number *

            </label>

            <input
              id="unitNumber"
              type="text"
              value={unitNumber}
              onChange={(event) =>
                setUnitNumber(event.target.value)
              }
              placeholder="Enter your apartment number"
              maxLength={50}
              required
              className="w-full rounded-xl border border-slate-300 bg-white px-4 py-3 text-slate-900 outline-none focus:border-teal-600 focus:ring-2 focus:ring-teal-100"
            />

          </div>


          {/* Lease information heading */}

          <div className="border-t border-slate-200 pt-5">

            <h2 className="font-semibold text-slate-900">

              Lease information

            </h2>

            <p className="mt-1 text-sm text-slate-500">

              Enter the dates of your current lease.

            </p>

          </div>


          {/* Lease type selection */}

          <fieldset>

            <legend className="mb-3 text-sm font-medium text-slate-700">

              Lease type *

            </legend>

            <div className="space-y-2">

              <label className="flex cursor-pointer items-center gap-3 rounded-xl border border-slate-200 p-3 text-sm text-slate-700">

                <input
                  type="radio"
                  name="leaseType"
                  checked={leaseType === "fixed_term"}
                  onChange={() =>
                    changeLeaseType("fixed_term")
                  }
                  className="accent-teal-700"
                />

                Fixed-term lease

              </label>

              <label className="flex cursor-pointer items-center gap-3 rounded-xl border border-slate-200 p-3 text-sm text-slate-700">

                <input
                  type="radio"
                  name="leaseType"
                  checked={leaseType === "month_to_month"}
                  onChange={() =>
                    changeLeaseType("month_to_month")
                  }
                  className="accent-teal-700"
                />

                Month-to-month

              </label>

            </div>

          </fieldset>


          {/* Lease start date */}

          <div>

            <label
              htmlFor="leaseStartDate"
              className="mb-2 block text-sm font-medium text-slate-700"
            >

              Lease start date *

            </label>

            <input
              id="leaseStartDate"
              type="date"
              value={leaseStartDate}
              max={todayDate}
              onChange={(event) =>
                setLeaseStartDate(event.target.value)
              }
              required
              className="w-full rounded-xl border border-slate-300 bg-white px-4 py-3 text-slate-900 outline-none focus:border-teal-600 focus:ring-2 focus:ring-teal-100"
            />

          </div>


          {/* Only show an end date for fixed-term leases. */}

          {leaseType === "fixed_term" && (

            <div>

              <label
                htmlFor="leaseEndDate"
                className="mb-2 block text-sm font-medium text-slate-700"
              >

                Lease end date *

              </label>

              <input
                id="leaseEndDate"
                type="date"
                value={leaseEndDate}
                min={todayDate}
                onChange={(event) =>
                  setLeaseEndDate(event.target.value)
                }
                required
                className="w-full rounded-xl border border-slate-300 bg-white px-4 py-3 text-slate-900 outline-none focus:border-teal-600 focus:ring-2 focus:ring-teal-100"
              />

            </div>

          )}


          {/* Privacy and renewal information */}

          <div className="rounded-xl bg-teal-50 p-4 text-sm leading-relaxed text-teal-900">

            <p className="font-medium">

              Your information is private.

            </p>

            <p className="mt-1">

              Your apartment number and lease dates will
              not be displayed to other residents.

            </p>

            <p className="mt-2">

              You will be asked to confirm your residency
              at least once a year, or sooner if your
              lease expires.

            </p>

          </div>


          {/* Display validation and submission errors */}

          {error && (

            <div
              role="alert"
              className="rounded-xl bg-red-50 p-3 text-sm text-red-700"
            >

              {error}

            </div>

          )}


          {/* Submit request button */}

          <button
            type="submit"
            disabled={submitting}
            className="w-full rounded-xl bg-teal-700 px-4 py-3 font-medium text-white transition hover:bg-teal-800 disabled:cursor-not-allowed disabled:opacity-50"
          >

            {submitting
              ? "Submitting request..."
              : "Request verification"}

          </button>


          {/* Return to community search */}

          <Link
            href="/find-community"
            className="block text-center text-sm font-medium text-teal-700 hover:text-teal-900"
          >

            Back to community search

          </Link>

        </form>

      </div>

    </main>

  );

}


// --------------------------------------------------
// EXPORT THE PAGE
// --------------------------------------------------

// Suspense allows Next.js to safely read URL parameters.

export default function JoinCommunityPage() {

  return (

    <Suspense
      fallback={
        <div className="flex min-h-screen items-center justify-center bg-slate-50 text-slate-500">
          Loading...
        </div>
      }
    >

      <JoinCommunityForm />

    </Suspense>

  );

}
