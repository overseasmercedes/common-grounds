
import { createClient } from "@/lib/supabase/client";


// Describe a comment returned by the database.

export type PostComment = {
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
};


// Describe the information needed to create a comment.

export type CreateCommentInput = {
  postId: string;
  body: string;
  parentCommentId?: string | null;
};


// Retrieve all comments and replies for a post.

export async function getPostComments(
  postId: string
): Promise<PostComment[]> {

  const supabase = createClient();

  const { data, error } = await supabase.rpc(
    "get_post_comments",
    {
      p_post_id: postId,
    }
  );

  if (error) throw error;

  return data ?? [];
}


// Create a new comment or reply.

export async function createComment(
  input: CreateCommentInput
): Promise<void> {

  const supabase = createClient();

  // Remove unnecessary spaces.

  const body = input.body.trim();

  // Prevent empty or excessively long comments.

  if (!body || body.length > 2000) {
    throw new Error(
      "Enter a comment between 1 and 2000 characters."
    );
  }

  // Save the comment.
  // A parent comment ID makes it a reply.

  const { error } = await supabase
    .from("post_comments")
    .insert({
      post_id: input.postId,
      parent_comment_id: input.parentCommentId ?? null,
      body: body,
    });

  if (error) throw error;
}


// Edit a comment belonging to the resident.

export async function editMyComment(
  commentId: string,
  body: string
): Promise<void> {

  const supabase = createClient();

  const { error } = await supabase.rpc(
    "edit_my_comment",
    {
      p_comment_id: commentId,
      p_body: body.trim(),
    }
  );

  if (error) throw error;
}


// Delete a comment belonging to the resident.
// Existing replies will remain available.

export async function deleteMyComment(
  commentId: string
): Promise<void> {

  const supabase = createClient();

  const { error } = await supabase.rpc(
    "delete_my_comment",
    {
      p_comment_id: commentId,
    }
  );

  if (error) throw error;
}
