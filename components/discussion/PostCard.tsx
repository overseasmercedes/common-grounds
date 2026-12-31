
"use client";

import { useState } from "react";

import PostImages from "./PostImages";

import {
  setPostReaction,
  setPostRemovalVote,
  editMyPost,
  deleteMyPost,
  type CommunityPost,
  type PostCategory,
  type PostReaction,
} from "@/lib/discussion/posts";


// Define the information received by the post card.

type PostCardProps = {
  post: CommunityPost;
  onPostChanged: () => void;
  onOpenComments: (postId: string) => void;
};


// Define the display names for post categories.

const categoryLabels: Record<PostCategory, string> = {
  general: "General",
  question: "Question",
  event: "Event",
  recommendation: "Recommendation",
};


// Format the post creation date.

function formatPostDate(date: string): string {

  return new Date(date).toLocaleString(undefined, {
    month: "short",
    day: "numeric",
    hour: "numeric",
    minute: "2-digit",
  });

}


// Create the post card.

export default function PostCard({
  post,
  onPostChanged,
  onOpenComments,
}: PostCardProps) {

  // Track the post menu and editing form.

  const [menuOpen, setMenuOpen] = useState(false);

  const [editing, setEditing] = useState(false);

  const [busy, setBusy] = useState(false);

  const [error, setError] = useState("");


  // Store the editable post information.

  const [category, setCategory] =
    useState<PostCategory>(post.category);

  const [title, setTitle] =
    useState(post.title ?? "");

  const [body, setBody] =
    useState(post.body ?? "");


  // Generate initials for the resident's avatar.

  const initials = post.author_name
    .trim()
    .split(/\s+/)
    .slice(0, 2)
    .map((name) => name.charAt(0))
    .join("")
    .toUpperCase();


  // Display an error if an action fails.

  function showError(err: unknown) {

    const message =
      typeof err === "object" &&
      err !== null &&
      "message" in err
        ? String(err.message)
        : "Something went wrong. Please try again.";

    setError(message);

  }


  // Add, change, or withdraw a reaction.

  async function handleReaction(
    reaction: PostReaction
  ) {

    if (busy) return;

    setBusy(true);

    setError("");

    try {

      // Clicking the same reaction removes it.

      const nextReaction =
        post.my_reaction === reaction
          ? null
          : reaction;

      await setPostReaction(
        post.post_id,
        nextReaction
      );

      onPostChanged();

    } catch (err) {

      showError(err);

    } finally {

      setBusy(false);

    }

  }


  // Submit or withdraw a removal vote.

  async function handleRemovalVote() {

    if (busy) return;

    const nextVote = !post.my_removal_vote;


    // Confirm before submitting a removal vote.

    if (
      nextVote &&
      !window.confirm(
        "Vote to remove this post? Posts are automatically removed after 10 eligible residents vote for removal."
      )
    ) {

      return;

    }

    setBusy(true);

    setError("");

    setMenuOpen(false);

    try {

      await setPostRemovalVote(
        post.post_id,
        nextVote
      );

      onPostChanged();

    } catch (err) {

      showError(err);

    } finally {

      setBusy(false);

    }

  }


  // Open the post editing form.

  function startEditing() {

    setCategory(post.category);

    setTitle(post.title ?? "");

    setBody(post.body ?? "");

    setMenuOpen(false);

    setError("");

    setEditing(true);

  }


  // Save changes to the post.

  async function handleSaveEdit() {

    if (busy) return;

    setError("");

    // Prevent empty posts.

    if (!body.trim() && post.images.length === 0) {

      setError("A post must contain text or a photo.");

      return;

    }

    setBusy(true);

    try {

      await editMyPost(
        post.post_id,
        category,
        title.trim() || null,
        body.trim() || null
      );

      setEditing(false);

      onPostChanged();

    } catch (err) {

      showError(err);

    } finally {

      setBusy(false);

    }

  }


  // Delete a post belonging to the resident.

  async function handleDelete() {

    if (busy) return;

    if (
      !window.confirm(
        "Are you sure you want to delete this post?"
      )
    ) {

      return;

    }

    setBusy(true);

    setError("");

    setMenuOpen(false);

    try {

      await deleteMyPost(post.post_id);

      onPostChanged();

    } catch (err) {

      showError(err);

    } finally {

      setBusy(false);

    }

  }


  // Display the post.

  return (

    <article className="rounded-2xl border border-gray-200 bg-white p-5 shadow-sm">

      {/* Display the author and post information. */}

      <div className="flex items-start gap-3">

        <div className="flex h-11 w-11 shrink-0 items-center justify-center overflow-hidden rounded-full bg-teal-100 font-semibold text-teal-800">

          {initials}

        </div>

        <div className="min-w-0 flex-1">

          <p className="break-words font-semibold text-gray-900">

            {post.author_name}

            {post.is_own_post && (

              <span className="ml-2 text-xs font-normal text-gray-400">
                You
              </span>

            )}

          </p>

          <p className="text-xs text-gray-500">

            {formatPostDate(post.created_at)}

            {" · "}

            {categoryLabels[post.category]}

          </p>

        </div>


        {/* Display the post options menu. */}

        <div className="relative">

          <button
            type="button"
            aria-label="Post options"
            aria-expanded={menuOpen}
            disabled={busy || editing}
            onClick={() => setMenuOpen(!menuOpen)}
            className="rounded-lg px-3 py-1 text-xl text-gray-500 hover:bg-gray-100"
          >
            ⋯
          </button>

          {menuOpen && (

            <div className="absolute right-0 top-10 z-20 w-52 rounded-xl border border-gray-200 bg-white p-1 shadow-lg">

              {post.is_own_post ? (

                <>

                  <button
                    type="button"
                    onClick={startEditing}
                    className="w-full rounded-lg px-3 py-2 text-left text-sm text-gray-700 hover:bg-gray-100"
                  >
                    Edit post
                  </button>

                  <button
                    type="button"
                    onClick={handleDelete}
                    className="w-full rounded-lg px-3 py-2 text-left text-sm text-red-600 hover:bg-red-50"
                  >
                    Delete post
                  </button>

                </>

              ) : (

                <button
                  type="button"
                  onClick={handleRemovalVote}
                  className="w-full rounded-lg px-3 py-2 text-left text-sm text-red-600 hover:bg-red-50"
                >

                  {post.my_removal_vote
                    ? "Undo removal vote"
                    : "Vote to remove post"}

                </button>

              )}

            </div>

          )}

        </div>

      </div>


      {/* Display the editing form or post content. */}

      {editing ? (

        <div className="mt-4 space-y-3">

          <select
            aria-label="Post category"
            value={category}
            disabled={busy}
            onChange={(event) =>
              setCategory(
                event.target.value as PostCategory
              )
            }
            className="w-full rounded-lg border border-gray-300 bg-white px-3 py-2 text-gray-900"
          >
            <option value="general">General</option>
            <option value="question">Question</option>
            <option value="event">Event</option>
            <option value="recommendation">
              Recommendation
            </option>
          </select>

          <input
            aria-label="Post title"
            value={title}
            maxLength={150}
            placeholder="Title (optional)"
            disabled={busy}
            onChange={(event) =>
              setTitle(event.target.value)
            }
            className="w-full rounded-lg border border-gray-300 px-3 py-2 text-gray-900"
          />

          <textarea
            aria-label="Post content"
            value={body}
            maxLength={5000}
            rows={5}
            disabled={busy}
            onChange={(event) =>
              setBody(event.target.value)
            }
            className="w-full rounded-lg border border-gray-300 p-3 text-gray-900"
          />

          <div className="flex justify-end gap-2">

            <button
              type="button"
              disabled={busy}
              onClick={() => {
                setEditing(false);
                setError("");
              }}
              className="rounded-lg px-4 py-2 text-sm text-gray-600 hover:bg-gray-100"
            >
              Cancel
            </button>

            <button
              type="button"
              disabled={busy}
              onClick={handleSaveEdit}
              className="rounded-lg bg-teal-700 px-4 py-2 text-sm font-medium text-white disabled:opacity-50"
            >
              {busy ? "Saving..." : "Save changes"}
            </button>

          </div>

        </div>

      ) : (

        <div className="mt-4">

          {post.title && (

            <h2 className="mb-2 break-words text-lg font-semibold text-gray-900">

              {post.title}

            </h2>

          )}

          {post.body && (

            <p className="whitespace-pre-wrap break-words text-sm leading-relaxed text-gray-700">

              {post.body}

            </p>

          )}

        </div>

      )}


      {/* Display attached private photos. */}

      <PostImages images={post.images} />


      {/* Display errors. */}

      {error && (

        <p
          role="alert"
          className="mt-3 rounded-lg bg-red-50 p-3 text-sm text-red-700"
        >
          {error}
        </p>

      )}


      {/* Display likes, dislikes, and comments. */}

      <div className="mt-4 flex flex-wrap items-center gap-2 border-t border-gray-100 pt-3">

        {/* Like button. */}

        <button
          type="button"
          aria-label={`Like post, ${post.like_count} likes`}
          aria-pressed={post.my_reaction === "like"}
          disabled={busy || editing}
          onClick={() => handleReaction("like")}
          className={`flex items-center gap-2 rounded-lg px-3 py-2 text-sm ${
            post.my_reaction === "like"
              ? "bg-teal-100 text-teal-800"
              : "text-gray-500 hover:bg-gray-100"
          }`}
        >

          <svg
            viewBox="0 0 24 24"
            fill="none"
            stroke="currentColor"
            strokeWidth="1.7"
            strokeLinecap="round"
            strokeLinejoin="round"
            className="h-5 w-5"
          >
            <path d="M7 10v11H3V10z" />
            <path d="M7 10l5-7c2 0 3 1 3 3l-1 4h5a2 2 0 0 1 2 2l-2 7a2 2 0 0 1-2 2H7" />
          </svg>

          {post.like_count}

        </button>


        {/* Dislike button. */}

        <button
          type="button"
          aria-label={`Dislike post, ${post.dislike_count} dislikes`}
          aria-pressed={post.my_reaction === "dislike"}
          disabled={busy || editing}
          onClick={() => handleReaction("dislike")}
          className={`flex items-center gap-2 rounded-lg px-3 py-2 text-sm ${
            post.my_reaction === "dislike"
              ? "bg-gray-200 text-gray-900"
              : "text-gray-500 hover:bg-gray-100"
          }`}
        >

          <svg
            viewBox="0 0 24 24"
            fill="none"
            stroke="currentColor"
            strokeWidth="1.7"
            strokeLinecap="round"
            strokeLinejoin="round"
            className="h-5 w-5 rotate-180"
          >
            <path d="M7 10v11H3V10z" />
            <path d="M7 10l5-7c2 0 3 1 3 3l-1 4h5a2 2 0 0 1 2 2l-2 7a2 2 0 0 1-2 2H7" />
          </svg>

          {post.dislike_count}

        </button>


        {/* Open the post's comments. */}

        <button
          type="button"
          onClick={() => onOpenComments(post.post_id)}
          className="flex items-center gap-2 rounded-lg px-3 py-2 text-sm text-gray-500 hover:bg-gray-100"
        >

          <svg
            viewBox="0 0 24 24"
            fill="none"
            stroke="currentColor"
            strokeWidth="1.7"
            strokeLinecap="round"
            strokeLinejoin="round"
            className="h-5 w-5"
          >
            <path d="M21 11.5a8.5 8.5 0 0 1-8.5 8.5 9 9 0 0 1-4-.9L3 21l1.9-5.5a9 9 0 0 1-.9-4A8.5 8.5 0 0 1 12.5 3h.5a8.5 8.5 0 0 1 8 8z" />
          </svg>

          {post.comment_count}

          <span className="hidden sm:inline">
            Comments
          </span>

        </button>


        {/* Privately indicate the resident's removal vote. */}

        {post.my_removal_vote && (

          <span className="ml-auto text-xs text-gray-500">
            Removal vote submitted
          </span>

        )}

      </div>

    </article>

  );

}
