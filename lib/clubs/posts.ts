
import { createClient } from "../supabase/client";


// ==========================================
// 1. DEFINE DISCUSSION DATA TYPES
// ==========================================

// Available post reactions.

export type ClubPostReaction =
  | "like"
  | "dislike"
  | null;


// Information returned by the club feed.

export interface ClubPost {
  post_id: string;
  author_id: string;
  author_name: string;
  author_avatar_url: string | null;
  title: string | null;
  body: string;
  created_at: string;
  updated_at: string;
  is_own_post: boolean;
  like_count: number;
  dislike_count: number;
  comment_count: number;
  my_reaction: ClubPostReaction;
}


// Information required to publish a post.

export interface CreateClubPostInput {
  clubId: string;
  title: string;
  body: string;
}


// Information returned for comments and replies.

export interface ClubComment {
  comment_id: string;
  parent_comment_id: string | null;
  author_id: string | null;
  author_name: string | null;
  author_avatar_url: string | null;
  body: string;
  created_at: string;
  updated_at: string;
  is_own_comment: boolean;
  is_deleted: boolean;
}


// Information required to create a comment.

export interface CreateClubCommentInput {
  postId: string;
  body: string;
  parentCommentId?: string | null;
}


// ==========================================
// 2. RETRIEVE THE CLUB DISCUSSION FEED
// ==========================================

export async function getClubFeed(
  clubId: string,
  limit = 20,
  offset = 0
): Promise<ClubPost[]> {

  const supabase = createClient();

  const { data, error } = await supabase.rpc(
    "get_club_feed",
    {
      p_club_id: clubId,
      p_limit: limit,
      p_offset: offset,
    }
  );

  if (error) throw error;

  return data ?? [];
}


// ==========================================
// 3. PUBLISH A NEW CLUB POST
// ==========================================

export async function publishClubPost(
  input: CreateClubPostInput
): Promise<string> {

  const supabase = createClient();

  const { data, error } = await supabase.rpc(
    "publish_club_post",
    {
      p_club_id: input.clubId,
      p_title: input.title,
      p_body: input.body,
    }
  );

  if (error) throw error;

  return data;
}


// ==========================================
// 4. EDIT YOUR OWN CLUB POST
// ==========================================

export async function editMyClubPost(
  postId: string,
  title: string,
  body: string
): Promise<void> {

  const supabase = createClient();

  const { error } = await supabase.rpc(
    "edit_my_club_post",
    {
      p_post_id: postId,
      p_title: title,
      p_body: body,
    }
  );

  if (error) throw error;
}


// ==========================================
// 5. DELETE YOUR OWN CLUB POST
// ==========================================

export async function deleteMyClubPost(
  postId: string
): Promise<void> {

  const supabase = createClient();

  const { error } = await supabase.rpc(
    "delete_my_club_post",
    {
      p_post_id: postId,
    }
  );

  if (error) throw error;
}


// ==========================================
// 6. LIKE OR DISLIKE A CLUB POST
// ==========================================

// A null reaction removes the existing reaction.

export async function setClubPostReaction(
  postId: string,
  reaction: ClubPostReaction
): Promise<void> {

  const supabase = createClient();

  const { error } = await supabase.rpc(
    "set_club_post_reaction",
    {
      p_post_id: postId,
      p_reaction_type: reaction,
    }
  );

  if (error) throw error;
}


// ==========================================
// 7. RETRIEVE COMMENTS AND REPLIES
// ==========================================

export async function getClubPostComments(
  postId: string
): Promise<ClubComment[]> {

  const supabase = createClient();

  const { data, error } = await supabase.rpc(
    "get_club_post_comments",
    {
      p_post_id: postId,
    }
  );

  if (error) throw error;

  return data ?? [];
}


// ==========================================
// 8. CREATE A COMMENT OR REPLY
// ==========================================

export async function createClubComment(
  input: CreateClubCommentInput
): Promise<string> {

  const supabase = createClient();

  const { data, error } = await supabase.rpc(
    "create_club_comment",
    {
      p_post_id: input.postId,
      p_body: input.body,
      p_parent_comment_id:
        input.parentCommentId ?? null,
    }
  );

  if (error) throw error;

  return data;
}


// ==========================================
// 9. EDIT YOUR OWN COMMENT
// ==========================================

export async function editMyClubComment(
  commentId: string,
  body: string
): Promise<void> {

  const supabase = createClient();

  const { error } = await supabase.rpc(
    "edit_my_club_comment",
    {
      p_comment_id: commentId,
      p_body: body,
    }
  );

  if (error) throw error;
}


// ==========================================
// 10. DELETE YOUR OWN COMMENT
// ==========================================

export async function deleteMyClubComment(
  commentId: string
): Promise<void> {

  const supabase = createClient();

  const { error } = await supabase.rpc(
    "delete_my_club_comment",
    {
      p_comment_id: commentId,
    }
  );

  if (error) throw error;
}
