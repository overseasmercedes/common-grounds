
"use client";

import { useEffect, useState } from "react";

import {
  getClubFeed,
  publishClubPost,
  editMyClubPost,
  deleteMyClubPost,
  setClubPostReaction,
  getClubPostComments,
  createClubComment,
  editMyClubComment,
  deleteMyClubComment,
  type ClubPost,
  type ClubComment,
  type ClubPostReaction,
} from "../../lib/clubs/posts";


// ==========================================
// 1. DEFINE COMPONENT PROPERTIES
// ==========================================

interface ClubDiscussionProps {
  clubId: string;
  isArchived: boolean;
}


// Shared styling for buttons and text fields.

const primaryButton =
  "rounded-xl bg-teal-700 px-4 py-2.5 text-sm font-medium text-white hover:bg-teal-800 disabled:opacity-50";

const secondaryButton =
  "rounded-xl border border-stone-200 px-4 py-2 text-sm text-stone-600 hover:bg-stone-50 disabled:opacity-50";

const textField =
  "w-full rounded-xl border border-stone-300 p-3 text-sm text-stone-900 outline-none focus:border-teal-600";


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


// Format dates for the resident's local time.

function formatDate(date: string): string {

  return new Date(date).toLocaleString(
    undefined,
    {
      month: "short",
      day: "numeric",
      year: "numeric",
      hour: "numeric",
      minute: "2-digit",
    }
  );

}


// ==========================================
// 2. MAIN DISCUSSION COMPONENT
// ==========================================

export default function ClubDiscussion({
  clubId,
  isArchived,
}: ClubDiscussionProps) {

  const [posts, setPosts] = useState<ClubPost[]>([]);

  const [loading, setLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");

  const [showComposer, setShowComposer] = useState(false);

  const [title, setTitle] = useState("");
  const [body, setBody] = useState("");

  const [editingPost, setEditingPost] =
    useState<string | null>(null);

  const [openComments, setOpenComments] =
    useState<string | null>(null);

  const [hasMore, setHasMore] = useState(false);

  const pageSize = 20;


  // ==========================================
  // 3. LOAD THE CLUB DISCUSSION FEED
  // ==========================================

  useEffect(() => {

    let cancelled = false;

    async function initialize() {

      setLoading(true);
      setError("");
      setPosts([]);
      setOpenComments(null);
      setHasMore(false);
      setEditingPost(null);
      setShowComposer(false);
      setTitle("");
      setBody("");

      try {

        const results = await getClubFeed(
          clubId,
          pageSize
        );

        if (!cancelled) {

          setPosts(results);
          setHasMore(results.length === pageSize);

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


  // Refresh the discussion after a change.

  async function refreshPosts() {

    try {

      const results = await getClubFeed(
        clubId,
        pageSize
      );

      setPosts(results);
      setHasMore(results.length === pageSize);

    } catch (err) {

      setPosts([]);
      setHasMore(false);

      throw err;

    }

  }


  // Load older posts when requested.

  async function loadMore() {

    setBusy(true);
    setError("");

    try {

      const results = await getClubFeed(
        clubId,
        pageSize,
        posts.length
      );

      setPosts((previous) => [

        ...previous,

        ...results.filter(
          (post) =>
            !previous.some(
              (existing) =>
                existing.post_id === post.post_id
            )
        ),

      ]);

      setHasMore(results.length === pageSize);

    } catch (err) {

      setPosts([]);
      setHasMore(false);
      setError(getErrorMessage(err));

    } finally {

      setBusy(false);

    }

  }


  // ==========================================
  // 4. HANDLE DISCUSSION ACTIONS
  // ==========================================

  async function runAction(
    action: () => Promise<unknown>
  ) {

    if (busy || isArchived) return;

    setBusy(true);
    setError("");

    try {

      await action();

      await refreshPosts();

    } catch (err) {

      setError(getErrorMessage(err));

    } finally {

      setBusy(false);

    }

  }


  // Reset the post composer.

  function resetComposer() {

    setTitle("");
    setBody("");
    setEditingPost(null);
    setShowComposer(false);

  }


  // ==========================================
  // 5. CREATE OR EDIT A POST
  // ==========================================

  async function handleSubmit(
    event: React.FormEvent
  ) {

    event.preventDefault();

    if (!body.trim()) return;

    await runAction(async () => {

      if (editingPost) {

        await editMyClubPost(
          editingPost,
          title,
          body
        );

      } else {

        await publishClubPost({

          clubId,
          title,
          body,

        });

      }

      resetComposer();

    });

  }


  function startEditing(post: ClubPost) {

    setEditingPost(post.post_id);
    setTitle(post.title ?? "");
    setBody(post.body);
    setShowComposer(true);

    window.scrollTo({
      top: 0,
      behavior: "smooth",
    });

  }


  // ==========================================
  // 6. DELETE A POST
  // ==========================================

  async function handleDelete(postId: string) {

    if (!window.confirm("Delete this post?")) return;

    await runAction(async () => {

      await deleteMyClubPost(postId);

      if (openComments === postId) {
        setOpenComments(null);
      }

      if (editingPost === postId) {
        resetComposer();
      }

    });

  }


  // ==========================================
  // 7. LIKE OR DISLIKE A POST
  // ==========================================

  async function handleReaction(
    post: ClubPost,
    reaction: ClubPostReaction
  ) {

    // Clicking the same reaction removes it.

    const nextReaction =
      post.my_reaction === reaction
        ? null
        : reaction;

    await runAction(() =>
      setClubPostReaction(
        post.post_id,
        nextReaction
      )
    );

  }


  // ==========================================
  // 8. DISPLAY THE DISCUSSION
  // ==========================================

  return (

    <section className="space-y-5">

      {/* Discussion heading */}

      <div className="flex items-center justify-between gap-3">

        <h2 className="text-xl font-semibold text-stone-900">
          Club Discussion
        </h2>

        {!isArchived && (

          <button

            disabled={busy}

            onClick={() => {

              if (showComposer) {
                resetComposer();
              } else {
                setShowComposer(true);
              }

            }}

            className={primaryButton}

          >

            {showComposer ? "Cancel" : "+ New Post"}

          </button>

        )}

      </div>


      {/* Error message */}

      {error && (

        <div className="rounded-xl border border-red-200 bg-red-50 p-4 text-sm text-red-700">

          {error}

        </div>

      )}


      {/* Create or edit a post */}

      {showComposer && !isArchived && (

        <form

          onSubmit={handleSubmit}

          className="space-y-4 rounded-2xl border border-stone-200 bg-white p-5"

        >

          <h3 className="font-semibold text-stone-900">

            {editingPost ? "Edit Post" : "Start a Discussion"}

          </h3>

          <input

            value={title}

            onChange={(e) => setTitle(e.target.value)}

            placeholder="Title (optional)"

            aria-label="Post title"

            maxLength={150}

            className={textField}

          />

          <textarea

            value={body}

            onChange={(e) => setBody(e.target.value)}

            placeholder="What would you like to share?"

            aria-label="Post content"

            maxLength={5000}

            rows={5}

            required

            className={textField}

          />

          <div className="flex items-center justify-between">

            <span className="text-xs text-stone-400">

              {body.length}/5000

            </span>

            <button

              type="submit"

              disabled={busy || !body.trim()}

              className={primaryButton}

            >

              {busy

                ? "Saving..."

                : editingPost

                ? "Save Changes"

                : "Publish Post"}

            </button>

          </div>

        </form>

      )}


      {/* Loading and empty states */}

      {loading ? (

        <p className="py-10 text-center text-stone-500">

          Loading discussions...

        </p>

      ) : posts.length === 0 ? (

        <div className="rounded-2xl border border-dashed border-stone-300 bg-white p-10 text-center">

          <h3 className="font-semibold text-stone-800">

            No discussions yet

          </h3>

          <p className="mt-2 text-sm text-stone-500">

            {isArchived

              ? "This club has no discussion history."

              : "Start a conversation with your club members."}

          </p>

        </div>

      ) : (

        posts.map((post) => (

          <article

            key={post.post_id}

            className="rounded-2xl border border-stone-200 bg-white p-5"

          >

            {/* Post author */}

            <div className="flex items-start gap-3">

              <div className="flex h-10 w-10 shrink-0 items-center justify-center rounded-full bg-teal-100 font-semibold text-teal-700">

                {post.author_name.slice(0, 2).toUpperCase()}

              </div>

              <div className="min-w-0 flex-1">

                <p className="font-semibold text-stone-900">

                  {post.author_name}

                </p>

                <p className="text-xs text-stone-400">

                  {formatDate(post.created_at)}

                  {post.updated_at !== post.created_at

                    ? " · Edited"

                    : ""}

                </p>

              </div>


              {/* Author-only controls */}

              {post.is_own_post && !isArchived && (

                <div className="flex gap-3 text-xs">

                  <button

                    disabled={busy}

                    onClick={() => startEditing(post)}

                    className="text-teal-700"

                  >

                    Edit

                  </button>

                  <button

                    disabled={busy}

                    onClick={() => handleDelete(post.post_id)}

                    className="text-red-600"

                  >

                    Delete

                  </button>

                </div>

              )}

            </div>


            {/* Post content */}

            {post.title && (

              <h3 className="mt-4 break-words text-lg font-semibold text-stone-900">

                {post.title}

              </h3>

            )}

            <p className="mt-3 whitespace-pre-wrap break-words text-sm leading-relaxed text-stone-700">

              {post.body}

            </p>


            {/* Reactions and comments */}

            <div className="mt-5 flex flex-wrap gap-2 border-t border-stone-100 pt-4">

              <button

                disabled={busy || isArchived}

                onClick={() => handleReaction(post, "like")}

                className={`rounded-full px-3 py-2 text-sm ${
                  post.my_reaction === "like"

                    ? "bg-teal-100 font-medium text-teal-800"

                    : "bg-stone-100 text-stone-600"
                }`}

              >

                Like · {post.like_count}

              </button>

              <button

                disabled={busy || isArchived}

                onClick={() => handleReaction(post, "dislike")}

                className={`rounded-full px-3 py-2 text-sm ${
                  post.my_reaction === "dislike"

                    ? "bg-teal-100 font-medium text-teal-800"

                    : "bg-stone-100 text-stone-600"
                }`}

              >

                Dislike · {post.dislike_count}

              </button>

              <button

                onClick={() =>
                  setOpenComments(
                    openComments === post.post_id

                      ? null

                      : post.post_id
                  )
                }

                className="rounded-full bg-stone-100 px-3 py-2 text-sm text-stone-600"

              >

                Comments · {post.comment_count}

              </button>

            </div>


            {/* Expand the comments section */}

            {openComments === post.post_id && (

              <ClubComments

                key={post.post_id}

                postId={post.post_id}

                isArchived={isArchived}

                onChanged={refreshPosts}

              />

            )}

          </article>

        ))

      )}


      {/* Load older posts */}

      {hasMore && (

        <button

          disabled={busy}

          onClick={loadMore}

          className={`w-full ${secondaryButton}`}

        >

          {busy ? "Loading..." : "Load Older Posts"}

        </button>

      )}

    </section>

  );

}


// ==========================================
// 9. CLUB COMMENTS COMPONENT
// ==========================================

function ClubComments({
  postId,
  isArchived,
  onChanged,
}: {
  postId: string;
  isArchived: boolean;
  onChanged: () => Promise<void>;
}) {

  const [comments, setComments] =
    useState<ClubComment[]>([]);

  const [loading, setLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");

  const [body, setBody] = useState("");

  const [replyTo, setReplyTo] =
    useState<ClubComment | null>(null);

  const [editing, setEditing] =
    useState<ClubComment | null>(null);


  // ==========================================
  // 10. LOAD COMMENTS
  // ==========================================

  useEffect(() => {

    let cancelled = false;

    async function initialize() {

      try {

        const results =
          await getClubPostComments(postId);

        if (!cancelled) {
          setComments(results);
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

  }, [postId]);


  // Refresh comments and update the post count.

  async function refreshComments() {

    try {

      const results =
        await getClubPostComments(postId);

      setComments(results);

      await onChanged();

    } catch (err) {

      setComments([]);

      throw err;

    }

  }


  // Reset the comment form.

  function resetForm() {

    setBody("");
    setReplyTo(null);
    setEditing(null);

  }


  // ==========================================
  // 11. CREATE OR EDIT A COMMENT
  // ==========================================

  async function handleSubmit(
    event: React.FormEvent
  ) {

    event.preventDefault();

    if (busy || isArchived || !body.trim()) return;

    setBusy(true);
    setError("");

    try {

      if (editing) {

        await editMyClubComment(
          editing.comment_id,
          body
        );

      } else {

        await createClubComment({

          postId,

          body,

          parentCommentId:
            replyTo?.comment_id ?? null,

        });

      }

      resetForm();

      await refreshComments();

    } catch (err) {

      setError(getErrorMessage(err));

    } finally {

      setBusy(false);

    }

  }


  // ==========================================
  // 12. DELETE A COMMENT
  // ==========================================

  async function handleDelete(commentId: string) {

    if (busy || isArchived) return;

    if (!window.confirm("Delete this comment?")) return;

    setBusy(true);
    setError("");

    try {

      await deleteMyClubComment(commentId);

      if (editing?.comment_id === commentId) {
        resetForm();
      }

      await refreshComments();

    } catch (err) {

      setError(getErrorMessage(err));

    } finally {

      setBusy(false);

    }

  }


  // ==========================================
  // 13. DISPLAY COMMENTS AND NESTED REPLIES
  // ==========================================

  function renderComment(
    comment: ClubComment,
    depth = 0
  ): React.ReactNode {

    const replies = comments.filter(
      (item) =>
        item.parent_comment_id === comment.comment_id
    );

    return (

      <div

        key={comment.comment_id}

        className={
          depth === 1
            ? "ml-5 border-l-2 border-stone-200 pl-3"
            : ""
        }

      >

        <div className="mb-3 rounded-xl bg-stone-50 p-3">

          {comment.is_deleted ? (

            <p className="text-sm italic text-stone-400">

              [Comment deleted]

            </p>

          ) : (

            <>

              <div className="flex flex-wrap items-center gap-2">

                <span className="text-sm font-semibold text-stone-800">

                  {comment.author_name}

                </span>

                <span className="text-xs text-stone-400">

                  {formatDate(comment.created_at)}

                </span>

              </div>

              <p className="mt-2 whitespace-pre-wrap break-words text-sm text-stone-700">

                {comment.body}

              </p>

              {!isArchived && (

                <div className="mt-2 flex gap-4 text-xs">

                  <button

                    disabled={busy}

                    onClick={() => {

                      setEditing(null);
                      setReplyTo(comment);
                      setBody("");

                    }}

                    className="text-teal-700"

                  >

                    Reply

                  </button>

                  {comment.is_own_comment && (

                    <>

                      <button

                        disabled={busy}

                        onClick={() => {

                          setReplyTo(null);
                          setEditing(comment);
                          setBody(comment.body);

                        }}

                        className="text-teal-700"

                      >

                        Edit

                      </button>

                      <button

                        disabled={busy}

                        onClick={() =>
                          handleDelete(comment.comment_id)
                        }

                        className="text-red-600"

                      >

                        Delete

                      </button>

                    </>

                  )}

                </div>

              )}

            </>

          )}

        </div>

        {/* Indent replies only one level
            to keep them readable on mobile. */}

        {replies.map((reply) =>
          renderComment(reply, depth + 1)
        )}

      </div>

    );

  }


  // ==========================================
  // 14. DISPLAY THE COMMENTS SECTION
  // ==========================================

  return (

    <div className="mt-5 border-t border-stone-100 pt-4">

      {error && (

        <p className="mb-3 text-sm text-red-600">

          {error}

        </p>

      )}

      {loading ? (

        <p className="text-sm text-stone-500">

          Loading comments...

        </p>

      ) : comments.length === 0 ? (

        <p className="mb-4 text-sm text-stone-500">

          No comments yet.

        </p>

      ) : (

        comments

          .filter(
            (comment) =>
              comment.parent_comment_id === null
          )

          .map((comment) =>
            renderComment(comment)
          )

      )}


      {/* Comment and reply form */}

      {!isArchived && (

        <form

          onSubmit={handleSubmit}

          className="mt-4 space-y-3"

        >

          {(replyTo || editing) && (

            <div className="flex items-center justify-between rounded-lg bg-teal-50 p-3 text-xs text-teal-800">

              <span>

                {editing

                  ? "Editing your comment"

                  : `Replying to ${replyTo?.author_name}`}

              </span>

              <button

                type="button"

                disabled={busy}

                onClick={resetForm}

              >

                Cancel

              </button>

            </div>

          )}

          <textarea

            value={body}

            onChange={(e) => setBody(e.target.value)}

            placeholder="Write a comment..."

            aria-label="Comment content"

            maxLength={2000}

            rows={3}

            required

            className={textField}

          />

          <div className="flex justify-end">

            <button

              type="submit"

              disabled={busy || !body.trim()}

              className={primaryButton}

            >

              {busy

                ? "Saving..."

                : editing

                ? "Save Changes"

                : replyTo

                ? "Post Reply"

                : "Post Comment"}

            </button>

          </div>

        </form>

      )}

    </div>

  );

}
