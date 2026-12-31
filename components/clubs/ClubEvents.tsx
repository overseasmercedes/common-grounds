
"use client";

import { useEffect, useState } from "react";

import {
  getClubEvents,
  createClubEvent,
  editClubEvent,
  cancelClubEvent,
  type ClubEvent,
  type ClubEventInput,
} from "../../lib/clubs/events";


// ==========================================
// 1. DEFINE COMPONENT PROPERTIES
// ==========================================

interface ClubEventsProps {
  clubId: string;
  isArchived: boolean;
}


// Shared button and input styling.

const primaryButton =
  "rounded-xl bg-teal-700 px-4 py-2.5 text-sm font-medium text-white hover:bg-teal-800 disabled:opacity-50";

const secondaryButton =
  "rounded-xl border border-stone-300 px-4 py-2 text-sm text-stone-600 hover:bg-stone-50 disabled:opacity-50";

const textField =
  "mt-2 w-full rounded-xl border border-stone-300 p-3 text-sm text-stone-900 outline-none focus:border-teal-600";


// ==========================================
// 2. HELPER FUNCTIONS
// ==========================================

// Convert database errors into readable messages.

function getErrorMessage(error: unknown): string {

  if (
    typeof error === "object" &&
    error !== null &&
    "message" in error
  ) {
    return String(error.message);
  }

  return "Something went wrong. Please try again.";

}


// Display event dates in the resident's local time.

function formatDate(date: string): string {

  return new Date(date).toLocaleString(
    undefined,
    {
      weekday: "short",
      month: "short",
      day: "numeric",
      year: "numeric",
      hour: "numeric",
      minute: "2-digit",
      timeZoneName: "short",
    }
  );

}


// Convert a database timestamp into a value
// that can be used in a local date/time input.

function toLocalInput(date: string): string {

  const localDate = new Date(date);

  const offset = localDate.getTimezoneOffset();

  return new Date(
    localDate.getTime() - offset * 60000
  )
    .toISOString()
    .slice(0, 16);

}


// ==========================================
// 3. MAIN EVENTS COMPONENT
// ==========================================

export default function ClubEvents({
  clubId,
  isArchived,
}: ClubEventsProps) {

  // Store the club's events.

  const [events, setEvents] =
    useState<ClubEvent[]>([]);


  // Track loading and actions.

  const [loading, setLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [message, setMessage] = useState("");


  // Track the selected event filter.

  const [filter, setFilter] =
    useState<"upcoming" | "history">("upcoming");


  // Store the event form.

  const [showForm, setShowForm] = useState(false);

  const [editingEvent, setEditingEvent] =
    useState<string | null>(null);

  const [title, setTitle] = useState("");
  const [description, setDescription] = useState("");
  const [location, setLocation] = useState("");
  const [startsAt, setStartsAt] = useState("");
  const [endsAt, setEndsAt] = useState("");


// ==========================================
// 4. LOAD CLUB EVENTS
// ==========================================

  useEffect(() => {

    let cancelled = false;

    async function initialize() {

      setLoading(true);
      setError("");
      setMessage("");
      setEvents([]);
      setShowForm(false);
      setEditingEvent(null);
      setFilter("upcoming");

      try {

        const results =
          await getClubEvents(clubId);

        if (!cancelled) {

          setEvents(results);

        }

      } catch (err) {

        if (!cancelled) {

          setError(getErrorMessage(err));

        }

      } finally {

        if (!cancelled) {

          setLoading(false);

        }

      }

    }

    initialize();

    return () => {

      cancelled = true;

    };

  }, [clubId]);


  // Refresh the event list after a change.

  async function refreshEvents() {

    try {

      const results =
        await getClubEvents(clubId);

      setEvents(results);

    } catch (err) {

      // Clear old events if access
      // cannot be confirmed.

      setEvents([]);

      throw err;

    }

  }


// ==========================================
// 5. HANDLE EVENT ACTIONS
// ==========================================

  async function runAction(
    action: () => Promise<unknown>,
    successMessage: string
  ) {

    if (busy || isArchived) return;

    setBusy(true);
    setError("");
    setMessage("");

    try {

      await action();

      await refreshEvents();

      setMessage(successMessage);

    } catch (err) {

      setError(getErrorMessage(err));

    } finally {

      setBusy(false);

    }

  }


// ==========================================
// 6. OPEN AND RESET THE EVENT FORM
// ==========================================

  function resetForm() {

    setTitle("");
    setDescription("");
    setLocation("");
    setStartsAt("");
    setEndsAt("");
    setEditingEvent(null);
    setShowForm(false);

  }


  function startCreating() {

    resetForm();

    setError("");
    setMessage("");

    setShowForm(true);

  }


  function startEditing(event: ClubEvent) {

    setEditingEvent(event.event_id);

    setTitle(event.title);

    setDescription(event.description ?? "");

    setLocation(event.location ?? "");

    setStartsAt(
      toLocalInput(event.starts_at)
    );

    setEndsAt(
      event.ends_at
        ? toLocalInput(event.ends_at)
        : ""
    );

    setError("");
    setMessage("");

    setShowForm(true);

    window.scrollTo({
      top: 0,
      behavior: "smooth",
    });

  }


// ==========================================
// 7. CREATE OR EDIT AN EVENT
// ==========================================

  async function handleSubmit(
    event: React.FormEvent
  ) {

    event.preventDefault();

    if (
      busy ||
      isArchived ||
      !title.trim() ||
      !startsAt
    ) return;


    // Convert local dates into timestamps.

    const start = new Date(startsAt);

    const end = endsAt
      ? new Date(endsAt)
      : null;


    // Make sure the dates are valid.

    if (
      Number.isNaN(start.getTime()) ||
      (end && Number.isNaN(end.getTime()))
    ) {

      setError("Please enter valid event dates.");

      return;

    }


    // Events must begin in the future.

    if (start.getTime() <= Date.now()) {

      setError(
        "The event must start in the future."
      );

      return;

    }


    // The end must be after the start.

    if (
      end &&
      end.getTime() <= start.getTime()
    ) {

      setError(
        "The end time must be after the start time."
      );

      return;

    }


    // Prepare the information for Supabase.

    const input: ClubEventInput = {

      title: title.trim(),

      description: description.trim(),

      location: location.trim(),

      startsAt: start.toISOString(),

      endsAt: end
        ? end.toISOString()
        : null,

    };


    const isEditing = Boolean(editingEvent);


    // Save the event.

    await runAction(async () => {

      if (editingEvent) {

        await editClubEvent(
          editingEvent,
          input
        );

      } else {

        await createClubEvent(
          clubId,
          input
        );

      }

      resetForm();

      setFilter("upcoming");

    }, isEditing
      ? "Event updated."
      : "Your event has been created."
    );

  }


// ==========================================
// 8. CANCEL AN EVENT
// ==========================================

  async function handleCancel(eventId: string) {

    const confirmed = window.confirm(
      "Cancel this event? It will remain visible in the club's event history."
    );

    if (!confirmed) return;

    await runAction(async () => {

      await cancelClubEvent(eventId);

      if (editingEvent === eventId) {

        resetForm();

      }

    }, "The event has been cancelled.");

  }


// ==========================================
// 9. FILTER AND SORT EVENTS
// ==========================================

  const now = Date.now();


  // An event remains current until its end time.
  // If no end time exists, use its start time.

  function isUpcoming(event: ClubEvent): boolean {

    return (

      !event.cancelled_at &&

      new Date(
        event.ends_at ?? event.starts_at
      ).getTime() > now

    );

  }


  const upcomingEvents = events

    .filter(isUpcoming)

    .sort(
      (a, b) =>
        new Date(a.starts_at).getTime() -
        new Date(b.starts_at).getTime()
    );


  const pastEvents = events

    .filter((event) => !isUpcoming(event))

    .sort(
      (a, b) =>
        new Date(b.starts_at).getTime() -
        new Date(a.starts_at).getTime()
    );


  const visibleEvents =
    filter === "upcoming"
      ? upcomingEvents
      : pastEvents;


// ==========================================
// 10. DISPLAY THE EVENTS COMPONENT
// ==========================================

  return (

    <section className="space-y-5">


      {/* Events heading */}

      <div className="flex items-center justify-between gap-3">

        <h2 className="text-xl font-semibold text-stone-900">

          Club Events

        </h2>

        {!isArchived && (

          <button

            disabled={busy || loading}

            onClick={() => {

              if (showForm) {

                resetForm();

              } else {

                startCreating();

              }

            }}

            className={primaryButton}

          >

            {showForm ? "Cancel" : "+ Create Event"}

          </button>

        )}

      </div>


      {/* Error and success messages */}

      {error && (

        <div className="rounded-xl border border-red-200 bg-red-50 p-4 text-sm text-red-700">

          {error}

        </div>

      )}

      {message && (

        <div className="rounded-xl border border-teal-200 bg-teal-50 p-4 text-sm text-teal-800">

          {message}

        </div>

      )}


      {/* Create or edit an event */}

      {showForm && !isArchived && (

        <form

          onSubmit={handleSubmit}

          className="space-y-5 rounded-2xl border border-stone-200 bg-white p-6"

        >

          <h3 className="text-lg font-semibold text-stone-900">

            {editingEvent
              ? "Edit Event"
              : "Organize an Event"}

          </h3>


          {/* Event title */}

          <label className="block text-sm font-medium text-stone-700">

            Event name

            <input

              value={title}

              onChange={(e) =>
                setTitle(e.target.value)
              }

              maxLength={150}

              required

              placeholder="e.g. Saturday morning fishing"

              className={textField}

            />

          </label>


          {/* Event description */}

          <label className="block text-sm font-medium text-stone-700">

            Description (optional)

            <textarea

              value={description}

              onChange={(e) =>
                setDescription(e.target.value)
              }

              maxLength={5000}

              rows={4}

              placeholder="What should members know about this event?"

              className={textField}

            />

          </label>


          {/* Event location */}

          <label className="block text-sm font-medium text-stone-700">

            Location (optional)

            <input

              value={location}

              onChange={(e) =>
                setLocation(e.target.value)
              }

              maxLength={300}

              placeholder="e.g. Magnuson Park"

              className={textField}

            />

          </label>


          {/* Event start and end times */}

          <div className="grid gap-4 sm:grid-cols-2">

            <label className="block text-sm font-medium text-stone-700">

              Starts

              <input

                type="datetime-local"

                value={startsAt}

                onChange={(e) =>
                  setStartsAt(e.target.value)
                }

                required

                className={textField}

              />

            </label>

            <label className="block text-sm font-medium text-stone-700">

              Ends (optional)

              <input

                type="datetime-local"

                value={endsAt}

                onChange={(e) =>
                  setEndsAt(e.target.value)
                }

                min={startsAt || undefined}

                className={textField}

              />

            </label>

          </div>

          <p className="text-xs text-stone-500">

            Event times use your device's local time zone.

          </p>


          {/* Form actions */}

          <div className="flex flex-wrap gap-3">

            <button

              type="submit"

              disabled={
                busy ||
                !title.trim() ||
                !startsAt
              }

              className={primaryButton}

            >

              {busy

                ? "Saving..."

                : editingEvent

                ? "Save Changes"

                : "Create Event"}

            </button>

            <button

              type="button"

              disabled={busy}

              onClick={resetForm}

              className={secondaryButton}

            >

              Cancel

            </button>

          </div>

        </form>

      )}


      {/* Event filters */}

      <div className="flex flex-wrap gap-2">

        <button

          onClick={() => setFilter("upcoming")}

          className={`rounded-full px-4 py-2 text-sm font-medium ${
            filter === "upcoming"

              ? "bg-teal-700 text-white"

              : "border border-stone-200 bg-white text-stone-600"
          }`}

        >

          Upcoming ({upcomingEvents.length})

        </button>

        <button

          onClick={() => setFilter("history")}

          className={`rounded-full px-4 py-2 text-sm font-medium ${
            filter === "history"

              ? "bg-teal-700 text-white"

              : "border border-stone-200 bg-white text-stone-600"
          }`}

        >

          Event History ({pastEvents.length})

        </button>

      </div>


      {/* Loading and empty states */}

      {loading ? (

        <p className="py-10 text-center text-stone-500">

          Loading events...

        </p>

      ) : visibleEvents.length === 0 ? (

        <div className="rounded-2xl border border-dashed border-stone-300 bg-white p-10 text-center">

          <h3 className="font-semibold text-stone-800">

            {filter === "upcoming"

              ? "No upcoming events"

              : "No past events"}

          </h3>

          <p className="mt-2 text-sm text-stone-500">

            {filter === "upcoming" && !isArchived

              ? "Organize something fun with your club members."

              : "There are no events to display."}

          </p>

        </div>

      ) : (


        /* Display individual event cards */

        visibleEvents.map((event) => {

          const startDate =
            new Date(event.starts_at);

          const hasStarted =
            startDate.getTime() <= now;

          const canManage =

            !isArchived &&

            event.can_manage &&

            !event.cancelled_at &&

            !hasStarted;


          return (

            <article

              key={event.event_id}

              className="rounded-2xl border border-stone-200 bg-white p-5"

            >

              <div className="flex items-start gap-4">


                {/* Calendar date */}

                <div className="flex w-16 shrink-0 flex-col items-center overflow-hidden rounded-xl border border-teal-100">

                  <div className="w-full bg-teal-700 py-1.5 text-center text-xs font-semibold uppercase text-white">

                    {startDate.toLocaleDateString(
                      undefined,
                      { month: "short" }
                    )}

                  </div>

                  <div className="py-2 text-2xl font-bold text-teal-800">

                    {startDate.getDate()}

                  </div>

                </div>


                {/* Event information */}

                <div className="min-w-0 flex-1">

                  {event.cancelled_at && (

                    <span className="mb-2 inline-block rounded-full bg-red-50 px-3 py-1 text-xs font-medium text-red-700">

                      Cancelled

                    </span>

                  )}

                  {!event.cancelled_at &&
                    hasStarted &&
                    isUpcoming(event) && (

                    <span className="mb-2 inline-block rounded-full bg-teal-50 px-3 py-1 text-xs font-medium text-teal-700">

                      In progress

                    </span>

                  )}

                  <h3 className="break-words text-lg font-semibold text-stone-900">

                    {event.title}

                  </h3>

                  <p className="mt-2 text-sm font-medium text-teal-700">

                    {formatDate(event.starts_at)}

                  </p>

                  {event.ends_at && (

                    <p className="mt-1 text-xs text-stone-500">

                      Ends: {formatDate(event.ends_at)}

                    </p>

                  )}

                  {event.location && (

                    <p className="mt-3 break-words text-sm text-stone-600">

                      Location: {event.location}

                    </p>

                  )}

                  <p className="mt-2 text-xs text-stone-400">

                    Organized by {event.organizer_name}

                  </p>

                </div>

              </div>


              {/* Event description */}

              {event.description && (

                <p className="mt-4 whitespace-pre-wrap break-words text-sm leading-relaxed text-stone-700">

                  {event.description}

                </p>

              )}


              {/* Organizer and leadership controls */}

              {canManage && (

                <div className="mt-5 flex flex-wrap gap-3 border-t border-stone-100 pt-4">

                  <button

                    disabled={busy}

                    onClick={() => startEditing(event)}

                    className={secondaryButton}

                  >

                    Edit Event

                  </button>

                  <button

                    disabled={busy}

                    onClick={() =>
                      handleCancel(event.event_id)
                    }

                    className="rounded-xl px-4 py-2 text-sm text-red-600 hover:bg-red-50 disabled:opacity-50"

                  >

                    Cancel Event

                  </button>

                </div>

              )}

            </article>

          );

        })

      )}

    </section>

  );

}
