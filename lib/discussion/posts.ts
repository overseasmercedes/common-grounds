
import { createClient } from "@/lib/supabase/client";


// Define the available post categories.

export type PostCategory =
  | "general"
  | "question"
  | "event"
  | "recommendation";


// Define the available reaction types.

export type PostReaction = "like" | "dislike" | null;


// Describe a photo attached to a post.

export type PostImage = {
  id: string;
  storage_path: string;
  display_order: number;
  alt_text: string | null;
};


// Describe a post returned by the community feed.

export type CommunityPost = {
  post_id: string;
  author_id: string;
  author_name: string;
  author_avatar_url: string | null;
  category: PostCategory;
  title: string | null;
  body: string | null;
  created_at: string;
  updated_at: string;
  is_own_post: boolean;
  like_count: number;
  dislike_count: number;
  comment_count: number;
  my_reaction: PostReaction;
  my_removal_vote: boolean;
  images: PostImage[];
};


// Describe the information needed to publish a post.

export type PublishPostInput = {
  communityId: string;
  category: PostCategory;
  title: string | null;
  body: string | null;
  imagePaths?: string[];
};


// Retrieve posts from the selected community.

export async function getCommunityFeed(
  communityId: string,
  limit = 20,
  offset = 0
): Promise<CommunityPost[]> {

  const supabase = createClient();

  const { data, error } = await supabase.rpc(
    "get_community_feed",
    {
      p_community_id: communityId,
      p_limit: limit,
      p_offset: offset,
    }
  );

  if (error) throw error;

  return data ?? [];
}


// Publish a new post with optional photos.

export async function publishPost(
  input: PublishPostInput
): Promise<string> {

  const supabase = createClient();

  const { data, error } = await supabase.rpc(
    "publish_post",
    {
      p_community_id: input.communityId,
      p_category: input.category,
      p_title: input.title,
      p_body: input.body,
      p_image_paths: input.imagePaths ?? [],
    }
  );

  if (error) throw error;

  return data;
}


// Add, change, or withdraw a like or dislike.

export async function setPostReaction(
  postId: string,
  reaction: PostReaction
): Promise<void> {

  const supabase = createClient();

  const { error } = await supabase.rpc(
    "set_post_reaction",
    {
      p_post_id: postId,
      p_reaction_type: reaction,
    }
  );

  if (error) throw error;
}


// Submit or withdraw a removal vote.
// Returns true if the post was removed.

export async function setPostRemovalVote(
  postId: string,
  vote: boolean
): Promise<boolean> {

  const supabase = createClient();

  const { data, error } = await supabase.rpc(
    "set_post_removal_vote",
    {
      p_post_id: postId,
      p_vote: vote,
    }
  );

  if (error) throw error;

  return data === true;
}


// Edit an existing post.

export async function editMyPost(
  postId: string,
  category: PostCategory,
  title: string | null,
  body: string | null
): Promise<void> {

  const supabase = createClient();

  const { error } = await supabase.rpc(
    "edit_my_post",
    {
      p_post_id: postId,
      p_category: category,
      p_title: title,
      p_body: body,
    }
  );

  if (error) throw error;
}


// Delete a post belonging to the resident.

export async function deleteMyPost(
  postId: string
): Promise<void> {

  const supabase = createClient();

  const { error } = await supabase.rpc(
    "delete_my_post",
    {
      p_post_id: postId,
    }
  );

  if (error) throw error;
}
