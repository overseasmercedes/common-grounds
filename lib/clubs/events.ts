
import { createClient } from "../supabase/client";


// ==========================================
// 1. DEFINE EVENT DATA TYPES
// ==========================================

// Information returned for club events.

export interface ClubEvent {
  event_id: string;
  organizer_id: string;
  organizer_name: string;
  title: string;
  description: string | null;
  location: string | null;
  starts_at: string;
  ends_at: string | null;
  cancelled_at: string | null;
  is_own_event: boolean;
  can_manage: boolean;
}


// Information required to create or edit
// a club event.

// Dates should be supplied as ISO timestamps.

export interface ClubEventInput {
  title: string;
  description: string;
  location: string;
  startsAt: string;
  endsAt: string | null;
}


// ==========================================
// 2. RETRIEVE CLUB EVENTS
// ==========================================

export async function getClubEvents(
  clubId: string
): Promise<ClubEvent[]> {

  const supabase = createClient();

  const { data, error } = await supabase.rpc(
    "get_club_events",
    {
      p_club_id: clubId,
    }
  );

  if (error) throw error;

  return data ?? [];
}


// ==========================================
// 3. CREATE A CLUB EVENT
// ==========================================

export async function createClubEvent(
  clubId: string,
  input: ClubEventInput
): Promise<string> {

  const supabase = createClient();

  const { data, error } = await supabase.rpc(
    "create_club_event",
    {
      p_club_id: clubId,
      p_title: input.title,
      p_description: input.description,
      p_location: input.location,
      p_starts_at: input.startsAt,
      p_ends_at: input.endsAt,
    }
  );

  if (error) throw error;

  return data;
}


// ==========================================
// 4. EDIT A CLUB EVENT
// ==========================================

export async function editClubEvent(
  eventId: string,
  input: ClubEventInput
): Promise<void> {

  const supabase = createClient();

  const { error } = await supabase.rpc(
    "edit_club_event",
    {
      p_event_id: eventId,
      p_title: input.title,
      p_description: input.description,
      p_location: input.location,
      p_starts_at: input.startsAt,
      p_ends_at: input.endsAt,
    }
  );

  if (error) throw error;
}


// ==========================================
// 5. CANCEL A CLUB EVENT
// ==========================================

// Cancellation preserves the event's history.

export async function cancelClubEvent(
  eventId: string
): Promise<void> {

  const supabase = createClient();

  const { error } = await supabase.rpc(
    "cancel_club_event",
    {
      p_event_id: eventId,
    }
  );

  if (error) throw error;
}
