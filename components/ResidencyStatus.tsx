
"use client";

import { useEffect, useState } from "react";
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
// RESIDENCY REQUEST TYPE
// --------------------------------------------------

// Information about a submitted residency request.

type ResidencyRequest = {
    id: string;
    community_id: string;
    unit_number: string;
    status: string;
    created_at: string;
    reviewed_at: string | null;
    lease_type: LeaseType;
    lease_start_date: string;
    lease_end_date: string | null;
};


// --------------------------------------------------
// DATE FORMATTING
// --------------------------------------------------

// Display dates in an easy-to-read format.

function formatLeaseDate(date: string | null) {

    if (!date) return "Not applicable";

    return new Date(
        `${date}T00:00:00Z`
    ).toLocaleDateString("en-US", {
        month: "long",
        day: "numeric",
        year: "numeric",
        timeZone: "UTC",
    });
}


// Format dates that include a time.

function formatTimestamp(date: string | null) {

    if (!date) return "Not available";

    return new Date(date).toLocaleDateString("en-US", {
        month: "long",
        day: "numeric",
        year: "numeric",
        timeZone: "UTC",
    });
}


// Display readable lease types.

function formatLeaseType(type: LeaseType) {

    return type === "month_to_month"
        ? "Month-to-month"
        : "Fixed-term lease";
}


// Calculate the number of days until expiration.

function getDaysRemaining(expiration: string) {

    const difference =
        new Date(expiration).getTime() - Date.now();

    return Math.max(
        0,
        Math.ceil(difference / 86400000)
    );
}


// --------------------------------------------------
// INFORMATION ROW
// --------------------------------------------------

// Display a label and its corresponding value.

function InformationRow({
    label,
    value,
}: {
    label: string;
    value: string;
}) {

    return (
        <div className="flex items-start justify-between gap-4 text-sm">

            <span className="text-gray-500">
                {label}
            </span>

            <span className="text-right font-medium text-gray-800">
                {value}
            </span>

        </div>
    );
}


// --------------------------------------------------
// LEASE INFORMATION
// --------------------------------------------------

// Reusable display for current and upcoming leases.

function LeaseInformation({
    leaseType,
    startDate,
    endDate,
}: {
    leaseType: LeaseType;
    startDate: string;
    endDate: string | null;
}) {

    return (
        <div className="space-y-2">

            <InformationRow
                label="Lease type"
                value={formatLeaseType(leaseType)}
            />

            <InformationRow
                label="Lease start date"
                value={formatLeaseDate(startDate)}
            />

            <InformationRow
                label="Lease end date"
                value={
                    leaseType === "month_to_month"
                        ? "No fixed end date"
                        : formatLeaseDate(endDate)
                }
            />

        </div>
    );
}


// --------------------------------------------------
// UPCOMING LEASE CARD
// --------------------------------------------------

// Display a lease that has already been scheduled.

function UpcomingLeaseCard({
    lease,
}: {
    lease: UpcomingLease;
}) {

    // Check whether the scheduled start date has arrived.

    const today = new Date()
        .toISOString()
        .slice(0, 10);

    const hasStarted =
        lease.lease_start_date <= today;


    return (
        <div className="space-y-3 rounded-lg border border-teal-200 bg-teal-50 p-4">

            <h4 className="font-semibold text-teal-800">

                {hasStarted
                    ? "Scheduled lease awaiting processing"
                    : "Upcoming lease scheduled"}

            </h4>


            <LeaseInformation
                leaseType={lease.lease_type}
                startDate={lease.lease_start_date}
                endDate={lease.lease_end_date}
            />


            <InformationRow
                label="Confirmed on"
                value={formatTimestamp(lease.confirmed_at)}
            />


            <p className="border-t border-teal-200 pt-3 text-sm text-teal-800">

                {hasStarted
                    ? "Your scheduled lease has reached its start date and is awaiting automatic processing."
                    : "Your new lease is scheduled to activate automatically on its start date."}

            </p>

        </div>
    );
}


// --------------------------------------------------
// VERIFIED RESIDENCY CARD
// --------------------------------------------------

// Display the resident's community and lease status.

function ResidencyCard({
    residency,
    upcomingLease,
}: {
    residency: RenewableResidency;
    upcomingLease?: UpcomingLease;
}) {

    const daysRemaining = getDaysRemaining(
        residency.verification_expires_at
    );


    return (
        <div className="space-y-4 rounded-xl border border-gray-200 p-4">

            {/* Community information */}

            <div>

                <h3 className="font-semibold text-gray-900">
                    {residency.community_name}
                </h3>

                <p className="text-sm text-gray-500">
                    Apartment {residency.unit_number}
                </p>


                {/* Verification status */}

                <span
                    className={`mt-2 inline-block rounded-full px-3 py-1 text-xs font-medium ${
                        residency.is_expired
                            ? "bg-red-100 text-red-700"
                            : "bg-teal-100 text-teal-800"
                    }`}
                >

                    {residency.is_expired
                        ? "Verification expired"
                        : "Verified resident"}

                </span>

            </div>


            {/* Original verification date */}

            <InformationRow
                label="Verified since"
                value={formatTimestamp(residency.verified_at)}
            />


            {/* Current lease information */}

            <div className="space-y-3 border-t border-gray-200 pt-4">

                <h4 className="text-sm font-semibold text-gray-900">
                    Current lease
                </h4>

                <LeaseInformation
                    leaseType={residency.lease_type}
                    startDate={residency.lease_start_date}
                    endDate={residency.lease_end_date}
                />

            </div>


            {/* Verification expiration information */}

            <div className="space-y-2 border-t border-gray-200 pt-4">

                <InformationRow
                    label="Last confirmed"
                    value={formatTimestamp(
                        residency.last_confirmed_at
                    )}
                />

                <InformationRow
                    label="Verification expires"
                    value={formatTimestamp(
                        residency.verification_expires_at
                    )}
                />

                {!residency.is_expired && (

                    <InformationRow
                        label="Days remaining"
                        value={`${daysRemaining} days`}
                    />

                )}

            </div>


            {/* Display a scheduled lease if one exists */}

            {upcomingLease && (

                <UpcomingLeaseCard
                    lease={upcomingLease}
                />

            )}


            {/* Expired verification notice */}

            {residency.is_expired && (

                <div className="rounded-lg bg-red-50 p-3 text-sm text-red-700">

                    {upcomingLease
                        ? "Your verification has expired and your scheduled renewal has not restored access. Contact support if this continues."
                        : "Your residency verification has expired. Renew your residency to restore community access."}

                </div>

            )}


            {/* Renewal available notice */}

            {!residency.is_expired &&
                residency.can_renew &&
                !upcomingLease && (

                <div className="rounded-lg bg-amber-50 p-3 text-sm text-amber-800">

                    Your renewal window is open.
                    You can confirm your lease information now.

                </div>

            )}


            {/* Renewal button */}

            {upcomingLease ? (

                <button
                    disabled
                    className="w-full cursor-not-allowed rounded-lg bg-gray-100 px-4 py-2.5 text-sm font-medium text-gray-500"
                >

                    Renewal already scheduled

                </button>

            ) : residency.can_renew ? (

                <Link
                    href={`/renew-residency?residency=${encodeURIComponent(
                        residency.residency_id
                    )}`}
                    className="block w-full rounded-lg bg-teal-700 px-4 py-2.5 text-center text-sm font-medium text-white hover:bg-teal-800"
                >

                    Renew residency

                </Link>

            ) : (

                <div className="space-y-2">

                    <button
                        disabled
                        className="w-full cursor-not-allowed rounded-lg bg-gray-100 px-4 py-2.5 text-sm font-medium text-gray-500"
                    >

                        Renew residency

                    </button>

                    <p className="text-center text-xs text-gray-500">

                        Renewal opens{" "}

                        {formatTimestamp(
                            residency.renewal_opens_at
                        )}

                    </p>

                </div>

            )}


            {/* Privacy notice */}

            <p className="text-xs text-gray-500">

                Your apartment number and lease information
                are private.

            </p>

        </div>
    );
}


// --------------------------------------------------
// RESIDENCY REQUEST CARD
// --------------------------------------------------

// Display the status of a submitted residency request.

function RequestCard({
    request,
    communityName,
}: {
    request: ResidencyRequest;
    communityName: string;
}) {

    const statusStyles: Record<string, string> = {

        pending: "bg-amber-100 text-amber-800",

        approved: "bg-teal-100 text-teal-800",

        rejected: "bg-red-100 text-red-700",

        cancelled: "bg-gray-100 text-gray-600",

    };


    const statusMessages: Record<string, string> = {

        pending:
            "Your residency request is awaiting verification. Community access will become available once your request is approved.",

        approved:
            "Your request was approved, but no current renewable residency is available.",

        rejected:
            "Your residency request was not approved.",

        cancelled:
            "Your residency request was cancelled.",

    };


    return (
        <div className="space-y-4 rounded-xl border border-gray-200 p-4">

            <div>

                <h3 className="font-semibold text-gray-900">
                    {communityName}
                </h3>

                <p className="text-sm text-gray-500">
                    Apartment {request.unit_number}
                </p>

                <span
                    className={`mt-2 inline-block rounded-full px-3 py-1 text-xs font-medium capitalize ${
                        statusStyles[request.status] ??
                        "bg-gray-100 text-gray-600"
                    }`}
                >

                    {request.status === "pending"
                        ? "Pending verification"
                        : request.status}

                </span>

            </div>


            <InformationRow
                label="Request submitted"
                value={formatTimestamp(request.created_at)}
            />


            {request.reviewed_at && (

                <InformationRow
                    label="Reviewed on"
                    value={formatTimestamp(request.reviewed_at)}
                />

            )}


            <div className="border-t border-gray-200 pt-4">

                <LeaseInformation
                    leaseType={request.lease_type}
                    startDate={request.lease_start_date}
                    endDate={request.lease_end_date}
                />

            </div>


            <p className="rounded-lg bg-gray-50 p-3 text-sm text-gray-600">

                {statusMessages[request.status] ??
                    "Residency request submitted."}

            </p>


            {request.status !== "pending" && (

                <Link
                    href="/find-community"
                    className="block rounded-lg bg-teal-700 px-4 py-2.5 text-center text-sm font-medium text-white hover:bg-teal-800"
                >

                    Find a community

                </Link>

            )}

        </div>
    );
}


// --------------------------------------------------
// MAIN RESIDENCY STATUS COMPONENT
// --------------------------------------------------

export default function ResidencyStatus() {

    // Store residency and upcoming lease information.

    const [residencies, setResidencies] =
        useState<RenewableResidency[]>([]);

    const [upcomingLeases, setUpcomingLeases] =
        useState<UpcomingLease[]>([]);

    const [request, setRequest] =
        useState<ResidencyRequest | null>(null);

    const [requestCommunityName, setRequestCommunityName] =
        useState("");

    const [loading, setLoading] =
        useState(true);

    const [error, setError] =
        useState("");



    // --------------------------------------------------
    // LOAD RESIDENCY INFORMATION
    // --------------------------------------------------

    useEffect(() => {

        let cancelled = false;


        async function loadResidencyInformation() {

            const supabase = createClient();


            try {

                // Identify the signed-in resident.

                const {
                    data: { user },
                    error: userError,
                } = await supabase.auth.getUser();


                if (userError || !user) {

                    throw new Error(
                        "Unable to identify your account."
                    );

                }


                // Load current residencies and scheduled
                // leases at the same time.

                const [
                    residencyData,
                    upcomingLeaseData,
                ] = await Promise.all([

                    getMyRenewableResidencies(),

                    getMyUpcomingLeases(),

                ]);


                // Retrieve the latest residency request.

                const {
                    data: requestData,
                    error: requestError,
                } = await supabase

                    .from("residency_requests")

                    .select(`
                        id,
                        community_id,
                        unit_number,
                        status,
                        created_at,
                        reviewed_at,
                        lease_type,
                        lease_start_date,
                        lease_end_date
                    `)

                    .eq("user_id", user.id)

                    .order("created_at", {
                        ascending: false,
                    })

                    .limit(1)

                    .maybeSingle();


                if (requestError) {

                    throw new Error(
                        "Unable to retrieve your residency request."
                    );

                }


                // Display pending requests, or request
                // history when no residency exists.

                const showRequest =
                    requestData &&
                    (
                        requestData.status === "pending" ||
                        residencyData.length === 0
                    );


                let communityName = "";


                if (showRequest && requestData) {

                    const {
                        data: communityData,
                        error: communityError,
                    } = await supabase

                        .from("communities")

                        .select("name")

                        .eq(
                            "id",
                            requestData.community_id
                        )

                        .maybeSingle();


                    if (communityError) {

                        throw new Error(
                            "Unable to retrieve community information."
                        );

                    }


                    communityName =
                        communityData?.name ??
                        "Community";

                }


                // Update the interface.

                if (!cancelled) {

                    setResidencies(residencyData);

                    setUpcomingLeases(upcomingLeaseData);

                    setRequest(
                        showRequest
                            ? requestData as ResidencyRequest
                            : null
                    );

                    setRequestCommunityName(
                        communityName
                    );

                }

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


        loadResidencyInformation();


        return () => {

            cancelled = true;

        };

    }, []);




    // --------------------------------------------------
    // LOADING AND ERROR STATES
    // --------------------------------------------------

    if (loading) {

        return (
            <p className="text-sm text-gray-500">

                Loading residency information...

            </p>
        );

    }


    if (error) {

        return (
            <div className="rounded-lg bg-red-50 p-3 text-sm text-red-700">

                {error}

            </div>
        );

    }




    // --------------------------------------------------
    // DISPLAY RESIDENCY INFORMATION
    // --------------------------------------------------

    return (
        <div className="space-y-4">

            {/* Display each eligible residency. */}

            {residencies.map((residency) => (

                <ResidencyCard

                    key={residency.residency_id}

                    residency={residency}

                    upcomingLease={upcomingLeases.find(

                        (lease) =>

                            lease.residency_id ===
                            residency.residency_id

                    )}

                />

            ))}


            {/* Display a residency request if applicable. */}

            {request && (

                <RequestCard

                    request={request}

                    communityName={requestCommunityName}

                />

            )}


            {/* Display an empty state for new residents. */}

            {residencies.length === 0 && !request && (

                <div className="space-y-3 rounded-xl border border-gray-200 p-4">

                    <h3 className="font-semibold text-gray-900">

                        Find your community

                    </h3>

                    <p className="text-sm text-gray-500">

                        Join your apartment community to
                        connect with your neighbors.

                    </p>

                    <Link
                        href="/find-community"
                        className="block rounded-lg bg-teal-700 px-4 py-2.5 text-center text-sm font-medium text-white hover:bg-teal-800"
                    >

                        Find a community

                    </Link>

                </div>

            )}

        </div>
    );
}
