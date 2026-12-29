
"use client";

import { useEffect, useState } from "react";

import Link from "next/link";

import { createClient } from "@/lib/supabase/client";

import {

  getMyRenewableResidencies,

  type RenewableResidency,

  type LeaseType,

} from "@/lib/community/membership";


// --------------------------------------------------
// DEFINE RESIDENCY REQUEST INFORMATION
// --------------------------------------------------

type ResidencyRequest = {

  id: string;
  community_id: string;
  unit_number: string;

  status:
    | "pending"
    | "approved"
    | "rejected"
    | "cancelled";

  created_at: string;
  reviewed_at: string | null;

  lease_type: LeaseType;
  lease_start_date: string;
  lease_end_date: string | null;

};


// --------------------------------------------------
// FORMAT LEASE DATES
// --------------------------------------------------

function formatLeaseDate(value: string) {

  return new Date(
    `${value}T00:00:00Z`
  ).toLocaleDateString("en-US", {

    month: "long",
    day: "numeric",
    year: "numeric",
    timeZone: "UTC",

  });

}


// --------------------------------------------------
// FORMAT VERIFICATION TIMESTAMPS
// --------------------------------------------------

function formatTimestamp(value: string) {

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
// FORMAT LEASE TYPES
// --------------------------------------------------

function formatLeaseType(value: LeaseType) {

  return value === "month_to_month"

    ? "Month-to-month"

    : "Fixed-term lease";

}


// --------------------------------------------------
// CALCULATE REMAINING VERIFICATION TIME
// --------------------------------------------------

function getDaysRemaining(expiration: string) {

  const remaining =
    new Date(expiration).getTime() - Date.now();

  return Math.max(

    0,

    Math.ceil(remaining / 86400000)

  );

}


// --------------------------------------------------
// CREATE A REUSABLE INFORMATION ROW
// --------------------------------------------------

function InformationRow({

  label,
  value,

}: {

  label: string;
  value: string;

}) {

  return (

    <div className="flex items-start justify-between gap-4 py-1.5 text-sm">

      <span className="text-slate-500">

        {label}

      </span>

      <span className="text-right font-medium text-slate-800">

        {value}

      </span>

    </div>

  );

}


// --------------------------------------------------
// DISPLAY PRIVATE LEASE INFORMATION
// --------------------------------------------------

function LeaseInformation({

  leaseType,
  leaseStart,
  leaseEnd,

}: {

  leaseType: LeaseType;
  leaseStart: string;
  leaseEnd: string | null;

}) {

  return (

    <div className="border-t border-slate-200 pt-4">

      <h4 className="mb-2 text-sm font-semibold text-slate-800">

        Lease information

      </h4>

      <InformationRow

        label="Lease type"

        value={formatLeaseType(leaseType)}

      />

      <InformationRow

        label="Lease start date"

        value={formatLeaseDate(leaseStart)}

      />

      <InformationRow

        label="Lease end date"

        value={

          leaseEnd

            ? formatLeaseDate(leaseEnd)

            : "No fixed end date"

        }

      />

    </div>

  );

}


// --------------------------------------------------
// DISPLAY AN ACTIVE OR EXPIRED RESIDENCY
// --------------------------------------------------

function ResidencyCard({

  residency,

}: {

  residency: RenewableResidency;

}) {

  // Determine the resident's current renewal status.

  const expired = residency.is_expired;

  const canRenew = residency.can_renew;

  const daysRemaining = getDaysRemaining(

    residency.verification_expires_at

  );


  // Create the renewal page link for this residency.

  const renewalUrl =

    `/renew-residency?residency=${encodeURIComponent(

      residency.residency_id

    )}`;


  return (

    <div className="space-y-4 rounded-xl border border-slate-200 p-4">


      {/* Community name and residency status */}

      <div className="flex items-start gap-3">

        <div className={

          expired

            ? "rounded-xl bg-red-50 p-3 text-red-700"

            : "rounded-xl bg-teal-50 p-3 text-teal-700"

        }>

          <svg

            xmlns="http://www.w3.org/2000/svg"

            width="24"

            height="24"

            viewBox="0 0 24 24"

            fill="none"

            stroke="currentColor"

            strokeWidth="1.7"

            strokeLinecap="round"

            strokeLinejoin="round"

            aria-hidden="true"

          >

            <rect

              x="4"

              y="3"

              width="16"

              height="18"

              rx="2"

            />

            <path d="M9 21v-4h6v4" />

            <path d="M9 7h.01M15 7h.01" />

            <path d="M9 12h.01M15 12h.01" />

          </svg>

        </div>


        <div className="min-w-0 flex-1">

          <h3 className="font-semibold text-slate-900">

            {residency.community_name}

          </h3>

          <p className="mt-1 text-sm text-slate-500">

            Apartment {residency.unit_number}

          </p>

          <span className={

            expired

              ? "mt-2 inline-block rounded-full bg-red-50 px-2.5 py-1 text-xs font-medium text-red-700"

              : "mt-2 inline-block rounded-full bg-teal-50 px-2.5 py-1 text-xs font-medium text-teal-700"

          }>

            {expired

              ? "Verification expired"

              : "Verified resident"}

          </span>

        </div>

      </div>


      {/* Original verification date */}

      <InformationRow

        label="Verified since"

        value={formatTimestamp(

          residency.verified_at

        )}

      />


      {/* Current lease information */}

      <LeaseInformation

        leaseType={residency.lease_type}

        leaseStart={residency.lease_start_date}

        leaseEnd={residency.lease_end_date}

      />


      {/* Renewal information */}

      <div className="border-t border-slate-200 pt-4">

        <h4 className="mb-2 text-sm font-semibold text-slate-800">

          Residency verification

        </h4>

        <InformationRow

          label="Last confirmed"

          value={

            residency.last_confirmed_at

              ? formatTimestamp(

                  residency.last_confirmed_at

                )

              : "Not yet recorded"

          }

        />

        <InformationRow

          label="Verification expiration"

          value={formatTimestamp(

            residency.verification_expires_at

          )}

        />

        {!expired && (

          <InformationRow

            label="Time remaining"

            value={

              daysRemaining === 1

                ? "1 day"

                : `${daysRemaining} days`

            }

          />

        )}

      </div>


      {/* Expired residency notice */}

      {expired && (

        <div className="rounded-xl bg-red-50 p-4">

          <h4 className="text-sm font-semibold text-red-800">

            Your verification has expired

          </h4>

          <p className="mt-2 text-sm leading-relaxed text-red-700">

            Your community access is temporarily suspended.

            Renew your residency to restore access.

          </p>

        </div>

      )}


      {/* Upcoming renewal notice */}

      {!expired && canRenew && (

        <div className="rounded-xl bg-amber-50 p-4">

          <h4 className="text-sm font-semibold text-amber-900">

            It is time to renew your residency

          </h4>

          <p className="mt-2 text-sm leading-relaxed text-amber-800">

            Confirm your continued occupancy and update

            your lease information before your

            verification expires.

          </p>

        </div>

      )}


      {/* Renewal button */}

      {canRenew ? (

        <Link

          href={renewalUrl}

          className="block w-full rounded-xl bg-teal-700 px-4 py-3 text-center text-sm font-medium text-white hover:bg-teal-800"

        >

          {expired

            ? "Renew and restore access"

            : "Renew residency"}

        </Link>

      ) : (

        <div className="space-y-2">

          <button

            type="button"

            disabled

            className="w-full cursor-not-allowed rounded-xl bg-slate-100 px-4 py-3 text-sm font-medium text-slate-400"

          >

            Renewal not yet available

          </button>

          <p className="text-center text-xs text-slate-500">

            Renewal opens on{" "}

            {formatTimestamp(

              residency.renewal_opens_at

            )}.

          </p>

        </div>

      )}


      {/* Privacy notice */}

      <p className="text-xs leading-relaxed text-slate-500">

        Your apartment number and lease information

        are private and are not displayed to other residents.

      </p>

    </div>

  );

}


// --------------------------------------------------
// DISPLAY A RESIDENCY REQUEST
// --------------------------------------------------

function RequestCard({

  request,
  communityName,

}: {

  request: ResidencyRequest;
  communityName: string;

}) {

  const statusLabels = {

    pending: "Pending verification",

    approved: "Request approved",

    rejected: "Request rejected",

    cancelled: "Request cancelled",

  };


  return (

    <div className="space-y-4 rounded-xl border border-slate-200 p-4">

      <div>

        <h3 className="font-semibold text-slate-900">

          {communityName}

        </h3>

        <p className="mt-1 text-sm text-slate-500">

          Apartment {request.unit_number}

        </p>

        <span className="mt-2 inline-block rounded-full bg-amber-50 px-2.5 py-1 text-xs font-medium text-amber-800">

          {statusLabels[request.status]}

        </span>

      </div>


      <InformationRow

        label="Request submitted"

        value={formatTimestamp(request.created_at)}

      />


      <LeaseInformation

        leaseType={request.lease_type}

        leaseStart={request.lease_start_date}

        leaseEnd={request.lease_end_date}

      />


      {/* Explain the current request status */}

      {request.status === "pending" && (

        <p className="rounded-xl bg-amber-50 p-3 text-sm leading-relaxed text-amber-800">

          Your residency request is awaiting review.

          Community access will become available once

          your residency is approved.

        </p>

      )}


      {request.status === "approved" && (

        <p className="rounded-xl bg-slate-50 p-3 text-sm text-slate-600">

          Your previous request was approved, but you

          do not currently have an active or renewable

          residency associated with this community.

        </p>

      )}


      {request.status === "rejected" && (

        <p className="text-sm text-slate-600">

          Your previous residency request was not approved.

        </p>

      )}


      {request.status === "cancelled" && (

        <p className="text-sm text-slate-600">

          Your previous residency request was cancelled.

        </p>

      )}


      {/* Allow a new request when none is pending */}

      {request.status !== "pending" && (

        <Link

          href="/find-community"

          className="block rounded-xl bg-teal-700 px-4 py-3 text-center text-sm font-medium text-white hover:bg-teal-800"

        >

          Find my community

        </Link>

      )}


      <p className="text-xs leading-relaxed text-slate-500">

        Your apartment number and lease information

        are private.

      </p>

    </div>

  );

}


// --------------------------------------------------
// CREATE THE MAIN RESIDENCY STATUS COMPONENT
// --------------------------------------------------

export default function ResidencyStatus() {

  const [residencies, setResidencies] =

    useState<RenewableResidency[]>([]);


  const [request, setRequest] =

    useState<ResidencyRequest | null>(null);


  const [communityName, setCommunityName] =

    useState("Your community");


  const [loading, setLoading] =

    useState(true);


  const [error, setError] =

    useState("");



  // --------------------------------------------------
  // LOAD THE USER'S RESIDENCY INFORMATION
  // --------------------------------------------------

  useEffect(() => {

    let cancelled = false;


    async function loadResidency() {

      setLoading(true);

      setError("");


      try {

        const supabase = createClient();


        // Identify the signed-in user.

        const {

          data: { user },

          error: userError,

        } = await supabase.auth.getUser();


        if (userError || !user) {

          throw new Error(

            "Unable to identify your account."

          );

        }


        // Retrieve active and expired renewable residencies.

        const renewableResidencies =

          await getMyRenewableResidencies();


        if (cancelled) return;


        setResidencies(renewableResidencies);


        // Retrieve the most recent residency request.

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


        if (cancelled) return;


        // Show pending requests even if the user
        // already has another renewable residency.

        // Otherwise, show request history only when
        // there are no renewable residencies.

        if (

          requestData &&

          (

            renewableResidencies.length === 0 ||

            requestData.status === "pending"

          )

        ) {

          setRequest(

            requestData as ResidencyRequest

          );


          // Retrieve the requested community's name.

          const {

            data: community,

            error: communityError,

          } = await supabase

            .from("communities")

            .select("name")

            .eq("id", requestData.community_id)

            .maybeSingle();


          if (communityError) {

            throw new Error(

              "Unable to retrieve community information."

            );

          }


          if (!cancelled) {

            setCommunityName(

              community?.name ?? "Your community"

            );

          }

        } else {

          setRequest(null);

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


    loadResidency();


    // Prevent updates after leaving the page.

    return () => {

      cancelled = true;

    };

  }, []);




  // --------------------------------------------------
  // DISPLAY THE LOADING STATE
  // --------------------------------------------------

  if (loading) {

    return (

      <p className="text-sm text-slate-500">

        Loading your community information...

      </p>

    );

  }




  // --------------------------------------------------
  // DISPLAY ERRORS
  // --------------------------------------------------

  if (error) {

    return (

      <div

        role="alert"

        className="rounded-xl bg-red-50 p-4 text-sm text-red-700"

      >

        {error}

      </div>

    );

  }




  // --------------------------------------------------
  // DISPLAY EXISTING RESIDENCIES AND REQUESTS
  // --------------------------------------------------

  if (residencies.length > 0 || request) {

    return (

      <div className="space-y-4">

        {residencies.map((residency) => (

          <ResidencyCard

            key={residency.residency_id}

            residency={residency}

          />

        ))}


        {request && (

          <RequestCard

            request={request}

            communityName={communityName}

          />

        )}

      </div>

    );

  }




  // --------------------------------------------------
  // DISPLAY THE NEW RESIDENT STATE
  // --------------------------------------------------

  return (

    <div className="space-y-4 rounded-xl border border-slate-200 p-4">

      <h3 className="font-semibold text-slate-900">

        You haven't joined a community yet

      </h3>

      <p className="text-sm leading-relaxed text-slate-500">

        Find your apartment community and submit a

        residency request to get started.

      </p>

      <Link

        href="/find-community"

        className="block rounded-xl bg-teal-700 px-4 py-3 text-center text-sm font-medium text-white hover:bg-teal-800"

      >

        Find my community

      </Link>

    </div>

  );

}
