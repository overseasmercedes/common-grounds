
"use client";

import { Suspense, useEffect, useState } from "react";
import { useSearchParams } from "next/navigation";
import Link from "next/link";

import { createClient } from "@/lib/supabase/client";

import {
    getMyRenewableResidencies,
    getMyUpcomingLeases,
    type RenewableResidency,
    type UpcomingLease,
    type LeaseType,
} from "@/lib/community/membership";


// --------------------------------------------------
// DATE HELPERS
// --------------------------------------------------

// Get today's date using the database's time zone.

function getToday() {

    return new Date().toISOString().slice(0, 10);
}


// Display a readable date.

function formatDate(value: string) {

    return new Date(
        value.length === 10
            ? `${value}T00:00:00Z`
            : value
    ).toLocaleDateString("en-US", {
        month: "long",
        day: "numeric",
        year: "numeric",
        timeZone: "UTC",
    });
}


// --------------------------------------------------
// RENEWAL FORM
// --------------------------------------------------

function RenewalForm() {

    const searchParams = useSearchParams();

    const residencyId = searchParams.get("residency");


    // Store the resident's current information.

    const [residency, setResidency] =
        useState<RenewableResidency | null>(null);

    const [upcomingLease, setUpcomingLease] =
        useState<UpcomingLease | null>(null);


    // Store the lease form values.

    const [leaseType, setLeaseType] =
        useState<LeaseType>("fixed_term");

    const [leaseStartDate, setLeaseStartDate] =
        useState("");

    const [leaseEndDate, setLeaseEndDate] =
        useState("");

    const [confirmed, setConfirmed] =
        useState(false);


    // Store loading and submission information.

    const [loading, setLoading] =
        useState(true);

    const [saving, setSaving] =
        useState(false);

    const [error, setError] =
        useState("");

    const [success, setSuccess] =
        useState<{
            scheduled: boolean;
            startDate: string;
            expiration: string;
        } | null>(null);


    // Determine whether the new lease starts in the future.

    const today = getToday();

    const isFutureLease =
        leaseStartDate !== "" &&
        leaseStartDate > today;



    // --------------------------------------------------
    // LOAD CURRENT RESIDENCY
    // --------------------------------------------------

    useEffect(() => {

        let cancelled = false;

        async function loadResidency() {

            try {

                if (!residencyId) {

                    throw new Error(
                        "No residency was selected."
                    );

                }


                // Retrieve the resident's lease information.

                const [residencies, upcomingLeases] =
                    await Promise.all([

                        getMyRenewableResidencies(),

                        getMyUpcomingLeases(),

                    ]);


                const selectedResidency =
                    residencies.find(

                        (item) =>
                            item.residency_id === residencyId

                    );


                if (!selectedResidency) {

                    throw new Error(
                        "This residency is not available for renewal."
                    );

                }


                if (cancelled) return;


                // Store the current residency.

                setResidency(selectedResidency);


                // Check whether a renewal is already scheduled.

                setUpcomingLease(

                    upcomingLeases.find(

                        (item) =>
                            item.residency_id === residencyId

                    ) ?? null

                );


                // Prepopulate the form with current lease dates.

                setLeaseType(
                    selectedResidency.lease_type
                );

                setLeaseStartDate(
                    selectedResidency.lease_start_date
                );

                setLeaseEndDate(
                    selectedResidency.lease_end_date ?? ""
                );


            } catch (err) {

                if (!cancelled) {

                    setError(
                        err instanceof Error
                            ? err.message
                            : "Unable to load your residency."
                    );

                }

            } finally {

                if (!cancelled) {

                    setLoading(false);

                }

            }

        }


        loadResidency();


        return () => {

            cancelled = true;

        };

    }, [residencyId]);



    // --------------------------------------------------
    // SUBMIT RENEWAL
    // --------------------------------------------------

    async function handleSubmit(
        event: React.FormEvent<HTMLFormElement>
    ) {

        event.preventDefault();

        setError("");


        // Prevent duplicate or ineligible submissions.

        if (
            saving ||
            !residency ||
            !residency.can_renew ||
            upcomingLease
        ) {

            return;

        }


        // Require a lease start date.

        if (!leaseStartDate) {

            setError(
                "Please enter your lease start date."
            );

            return;

        }


        // Validate fixed-term lease dates.

        if (leaseType === "fixed_term") {

            if (!leaseEndDate) {

                setError(
                    "Please enter your lease end date."
                );

                return;

            }

            if (leaseEndDate < leaseStartDate) {

                setError(
                    "Your lease end date cannot be before your start date."
                );

                return;

            }

            if (leaseEndDate < getToday()) {

                setError(
                    "Your submitted lease has already expired."
                );

                return;

            }

        }


        // Expired residents must confirm a current lease.

        const scheduleRenewal =
            leaseStartDate > getToday();


        if (
            scheduleRenewal &&
            residency.is_expired
        ) {

            setError(
                "Your verification has expired. Please confirm a lease that has already started."
            );

            return;

        }


        // Require confirmation of continued residency.

        if (!confirmed) {

            setError(
                "Please confirm that you still live here."
            );

            return;

        }


        setSaving(true);


        try {

            const supabase = createClient();


            // Choose immediate or scheduled renewal.

            const functionName = scheduleRenewal

                ? "schedule_my_upcoming_lease"

                : "renew_my_residency";


            // Submit the lease information.

            const { data, error: renewalError } =
                await supabase.rpc(

                    functionName,

                    {
                        p_residency_id:
                            residency.residency_id,

                        p_lease_type:
                            leaseType,

                        p_lease_start_date:
                            leaseStartDate,

                        p_lease_end_date:
                            leaseType === "fixed_term"
                                ? leaseEndDate
                                : null,

                        p_confirm_occupancy:
                            confirmed,
                    }

                );


            // Display database validation messages.

            if (renewalError) {

                throw new Error(

                    renewalError.code === "P0001"

                        ? renewalError.message

                        : "Unable to renew your residency. Please try again."

                );

            }


            // Store the successful renewal information.

            setSuccess({

                scheduled: scheduleRenewal,

                startDate: leaseStartDate,

                expiration: data as string,

            });


        } catch (err) {

            setError(

                err instanceof Error

                    ? err.message

                    : "Unable to renew your residency."

            );

        } finally {

            setSaving(false);

        }

    }



    // --------------------------------------------------
    // LOADING STATE
    // --------------------------------------------------

    if (loading) {

        return (
            <p className="text-sm text-gray-500">

                Loading your residency...

            </p>
        );

    }



    // --------------------------------------------------
    // SUCCESS STATE
    // --------------------------------------------------

    if (success) {

        return (
            <div className="space-y-5">

                <div className="space-y-3 rounded-xl border border-teal-200 bg-teal-50 p-5">

                    <h2 className="text-lg font-semibold text-teal-800">

                        {success.scheduled

                            ? "Upcoming lease scheduled!"

                            : "Residency renewed!"}

                    </h2>


                    <p className="text-sm text-teal-800">

                        {success.scheduled

                            ? "Your new lease has been scheduled and will activate automatically on its start date."

                            : "Your residency information has been updated successfully."}

                    </p>


                    {success.scheduled && (

                        <p className="text-sm text-teal-800">

                            New lease begins:{" "}

                            <strong>
                                {formatDate(success.startDate)}
                            </strong>

                        </p>

                    )}


                    <p className="text-sm text-teal-800">

                        {success.scheduled

                            ? "Scheduled verification expiration: "

                            : "Verification expires: "}

                        <strong>
                            {formatDate(success.expiration)}
                        </strong>

                    </p>

                </div>


                <Link
                    href="/profile"
                    className="block rounded-lg bg-teal-700 px-4 py-3 text-center font-medium text-white hover:bg-teal-800"
                >

                    Return to profile

                </Link>

            </div>
        );

    }



    // --------------------------------------------------
    // UNAVAILABLE RESIDENCY
    // --------------------------------------------------

    if (!residency) {

        return (
            <div className="space-y-4">

                <p className="rounded-lg bg-red-50 p-3 text-sm text-red-700">

                    {error || "Residency unavailable."}

                </p>

                <Link
                    href="/profile"
                    className="text-sm font-medium text-teal-700"
                >

                    Return to profile

                </Link>

            </div>
        );

    }



    // --------------------------------------------------
    // RENEWAL ALREADY SCHEDULED
    // --------------------------------------------------

    if (upcomingLease) {

        return (
            <div className="space-y-4">

                <div className="space-y-2 rounded-lg bg-teal-50 p-4 text-sm text-teal-800">

                    <h2 className="font-semibold">

                        Renewal already scheduled

                    </h2>

                    <p>

                        Your scheduled lease begins{" "}

                        {formatDate(
                            upcomingLease.lease_start_date
                        )}.

                    </p>

                    <p>

                        No additional renewal is available
                        while this lease is scheduled.

                    </p>

                </div>

                <Link
                    href="/profile"
                    className="text-sm font-medium text-teal-700"
                >

                    Return to profile

                </Link>

            </div>
        );

    }



    // --------------------------------------------------
    // RENEWAL WINDOW NOT OPEN
    // --------------------------------------------------

    if (!residency.can_renew) {

        return (
            <div className="space-y-4">

                <p className="rounded-lg bg-gray-100 p-4 text-sm text-gray-600">

                    Your renewal window opens{" "}

                    {formatDate(
                        residency.renewal_opens_at
                    )}.

                </p>

                <Link
                    href="/profile"
                    className="text-sm font-medium text-teal-700"
                >

                    Return to profile

                </Link>

            </div>
        );

    }



    // --------------------------------------------------
    // DISPLAY RENEWAL FORM
    // --------------------------------------------------

    return (
        <form
            onSubmit={handleSubmit}
            className="space-y-5"
        >

            {/* Current community information */}

            <div className="space-y-1 rounded-lg bg-gray-50 p-4">

                <h2 className="font-semibold text-gray-900">

                    {residency.community_name}

                </h2>

                <p className="text-sm text-gray-500">

                    Apartment {residency.unit_number}

                </p>

                <p className="text-sm text-gray-500">

                    Current verification expires{" "}

                    {formatDate(
                        residency.verification_expires_at
                    )}

                </p>

            </div>


            {/* Expired verification notice */}

            {residency.is_expired && (

                <p className="rounded-lg bg-red-50 p-3 text-sm text-red-700">

                    Your verification has expired.
                    Confirm your current lease to restore
                    community access.

                </p>

            )}


            {/* Lease type */}

            <div className="space-y-2">

                <label
                    htmlFor="leaseType"
                    className="block text-sm font-medium text-gray-700"
                >

                    Lease type

                </label>

                <select
                    id="leaseType"
                    value={leaseType}
                    disabled={saving}
                    onChange={(event) => {

                        const newType =
                            event.target.value as LeaseType;

                        setLeaseType(newType);

                        setConfirmed(false);

                        if (newType === "month_to_month") {

                            setLeaseEndDate("");

                        }

                    }}
                    className="w-full rounded-lg border border-gray-300 bg-white px-3 py-3 text-gray-900"
                >

                    <option value="fixed_term">

                        Fixed-term lease

                    </option>

                    <option value="month_to_month">

                        Month-to-month

                    </option>

                </select>

            </div>


            {/* Lease start date */}

            <div className="space-y-2">

                <label
                    htmlFor="leaseStartDate"
                    className="block text-sm font-medium text-gray-700"
                >

                    Lease start date

                </label>

                <input
                    id="leaseStartDate"
                    type="date"
                    required
                    disabled={saving}
                    value={leaseStartDate}
                    max={
                        residency.is_expired
                            ? today
                            : undefined
                    }
                    onChange={(event) => {

                        setLeaseStartDate(
                            event.target.value
                        );

                        setConfirmed(false);

                    }}
                    className="w-full rounded-lg border border-gray-300 px-3 py-3 text-gray-900"
                />

                <p className="text-xs text-gray-500">

                    Enter the start date of your current
                    or newly renewed lease.

                </p>

            </div>


            {/* Lease end date */}

            {leaseType === "fixed_term" && (

                <div className="space-y-2">

                    <label
                        htmlFor="leaseEndDate"
                        className="block text-sm font-medium text-gray-700"
                    >

                        Lease end date

                    </label>

                    <input
                        id="leaseEndDate"
                        type="date"
                        required
                        disabled={saving}
                        value={leaseEndDate}
                        min={
                            leaseStartDate > today
                                ? leaseStartDate
                                : today
                        }
                        onChange={(event) => {

                            setLeaseEndDate(
                                event.target.value
                            );

                            setConfirmed(false);

                        }}
                        className="w-full rounded-lg border border-gray-300 px-3 py-3 text-gray-900"
                    />

                </div>

            )}


            {/* Explain how the renewal will be processed */}

            <div className="space-y-2 rounded-lg border border-teal-200 bg-teal-50 p-4 text-sm text-teal-800">

                <h3 className="font-semibold">

                    {isFutureLease

                        ? "Schedule your upcoming lease"

                        : "Renew your current residency"}

                </h3>

                <p>

                    {isFutureLease

                        ? "Your new lease will activate automatically on its start date. Your existing lease remains in effect until the transition."

                        : "Your verification will be updated immediately after your renewal is submitted."}

                </p>

                {isFutureLease && (

                    <p className="text-xs">

                        Your upcoming lease must begin
                        before or when your current
                        verification expires, without a
                        gap between leases.

                    </p>

                )}

            </div>


            {/* Confirm continued occupancy */}

            <label className="flex items-start gap-3 rounded-lg border border-gray-200 p-4">

                <input
                    type="checkbox"
                    checked={confirmed}
                    disabled={saving}
                    onChange={(event) => {

                        setConfirmed(
                            event.target.checked
                        );

                    }}
                    className="mt-1 h-4 w-4 accent-teal-700"
                />

                <span className="text-sm text-gray-700">

                    I confirm that I still live in this
                    apartment and that the lease
                    information provided is accurate.

                </span>

            </label>


            {/* Display validation errors */}

            {error && (

                <p
                    role="alert"
                    className="rounded-lg bg-red-50 p-3 text-sm text-red-700"
                >

                    {error}

                </p>

            )}


            {/* Submit the renewal */}

            <button
                type="submit"
                disabled={saving || !confirmed}
                className="w-full rounded-lg bg-teal-700 px-4 py-3 font-medium text-white hover:bg-teal-800 disabled:cursor-not-allowed disabled:opacity-50"
            >

                {saving

                    ? "Saving..."

                    : isFutureLease

                        ? "Schedule upcoming lease"

                        : "Renew residency"}

            </button>


            {/* Return without submitting */}

            <Link
                href="/profile"
                className="block text-center text-sm font-medium text-gray-500 hover:text-gray-700"
            >

                Cancel

            </Link>

        </form>
    );
}



// --------------------------------------------------
// RENEWAL PAGE
// --------------------------------------------------

export default function RenewResidencyPage() {

    return (
        <main className="flex min-h-screen justify-center bg-gray-50 px-4 py-10">

            <div className="w-full max-w-lg">

                <div className="space-y-2 pb-6">

                    <p className="text-sm font-semibold text-teal-700">

                        Common Grounds

                    </p>

                    <h1 className="text-2xl font-bold text-gray-900">

                        Renew your residency

                    </h1>

                    <p className="text-sm text-gray-500">

                        Confirm your lease information to
                        maintain access to your community.

                    </p>

                </div>


                <div className="rounded-xl border border-gray-200 bg-white p-6 shadow-sm">

                    <Suspense
                        fallback={
                            <p className="text-sm text-gray-500">

                                Loading...

                            </p>
                        }
                    >

                        <RenewalForm />

                    </Suspense>

                </div>

            </div>

        </main>
    );
}
