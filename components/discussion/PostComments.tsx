
"use client";

import { useEffect, useState } from "react";

import {
  getPostComments,
  createComment,
  editMyComment,
  deleteMyComment,
  type PostComment,
} from "@/lib/discussion/comments";


// Define the information received by the component.

type PostCommentsProps = {
  postId: string;
  onClose: () => void;
  onCommentsChanged: () => void;
};


// Format comment dates.

function formatCommentDate(date: string): string {

  return new Date(date).toLocaleString(undefined, {
    month: "short",
    day: "numeric",
    hour: "numeric",
    minute: "2-digit",
  });

}


// Create the comments component.

export default function PostComments({
  postId,
  onClose,
  onCommentsChanged,
}: PostCommentsProps) {

  // Store comments and loading information.

  const [comments, setComments] =
    useState<PostComment[]>([]);

  const [loading, setLoading] = useState(true);

  const [busy, setBusy] = useState(false);

  const [error, setError] = useState("");


  // Store the new comment or reply.

  const [body, setBody] = useState("");

  const [replyTo, setReplyTo] =
    useState<PostComment | null>(null);


  // Store information about the comment being edited.

  const [editingId, setEditingId] =
    useState<string | null>(null);

  const [editBody, setEditBody] = useState("");


  // Convert errors into readable messages.

  function showError(err: unknown) {

    const message =
      typeof err === "object" &&
      err !== null &&
      "message" in err
        ? String(err.message)
        : "Something went wrong. Please try again.";

    setError(message);

  }


  // Load comments when the component opens.

  useEffect(() => {

    let cancelled = false;

    async function loadComments() {

      try {

        const data = await getPostComments(postId);

        if (!cancelled) {

          setComments(data);

        }

      } catch (err) {

        if (!cancelled) {

          showError(err);

        }

      } finally {

        if (!cancelled) {

          setLoading(false);

        }

      }

    }

    loadComments();

    return () => {

      cancelled = true;

    };

  }, [postId]);


  // Refresh comments after a change.

  async function refreshComments() {

    const data = await getPostComments(postId);

    setComments(data);

    onCommentsChanged();

  }


  // Publish a new comment or reply.

  async function handleSubmit() {

    if (busy || !body.trim()) return;

    setBusy(true);

    setError("");

    try {

      await createComment({
        postId,
        body,
        parentCommentId:
          replyTo?.comment_id ?? null,
      });

      setBody("");

      setReplyTo(null);

      await refreshComments();

    } catch (err) {

      showError(err);

    } finally {

      setBusy(false);

    }

  }


  // Open the editing form for a comment.

  function startEditing(comment: PostComment) {

    setEditingId(comment.comment_id);

    setEditBody(comment.body);

    setError("");

  }


  // Save an edited comment.

  async function handleSaveEdit() {

    if (busy || !editingId || !editBody.trim()) {
      return;
    }

    setBusy(true);

    setError("");

    try {

      await editMyComment(editingId, editBody);

      setEditingId(null);

      setEditBody("");

      await refreshComments();

    } catch (err) {

      showError(err);

    } finally {

      setBusy(false);

    }

  }


  // Delete a comment belonging to the resident.

  async function handleDelete(commentId: string) {

    if (busy) return;

    if (!window.confirm("Delete this comment?")) {
      return;
    }

    setBusy(true);

    setError("");

    try {

      await deleteMyComment(commentId);

      if (replyTo?.comment_id === commentId) {

        setReplyTo(null);

      }

      if (editingId === commentId) {

        setEditingId(null);

        setEditBody("");

      }

      await refreshComments();

    } catch (err) {

      showError(err);

    } finally {

      setBusy(false);

    }

  }


  // Group replies by their parent comment.

  const repliesByParent =
    new Map<string, PostComment[]>();

  for (const comment of comments) {

    if (!comment.parent_comment_id) continue;

    const replies =
      repliesByParent.get(comment.parent_comment_id)
      ?? [];

    replies.push(comment);

    repliesByParent.set(
      comment.parent_comment_id,
      replies
    );

  }


  // Identify direct comments on the post.

  const rootComments = comments.filter(
    (comment) => comment.parent_comment_id === null
  );


  // Count visible comments and replies.

  const activeCommentCount = comments.filter(
    (comment) => !comment.is_deleted
  ).length;


  // Display an individual comment and its replies.

  function renderComment(
    comment: PostComment,
    depth = 0
  ) {

    const replies =
      repliesByParent.get(comment.comment_id) ?? [];


    // Generate initials for the resident's avatar.

    const initials = (comment.author_name ?? "")
      .trim()
      .split(/\s+/)
      .slice(0, 2)
      .map((name) => name.charAt(0))
      .join("")
      .toUpperCase();


    return (

      <div
        key={comment.comment_id}
        className={
          depth === 1
            ? "ml-4 border-l-2 border-teal-100 pl-3"
            : ""
        }
      >

        <div className="flex items-start gap-3 py-3">

          {/* Display the resident's avatar. */}

          <div className="flex h-8 w-8 shrink-0 items-center justify-center rounded-full bg-teal-100 text-xs font-semibold text-teal-800">

            {comment.is_deleted ? "–" : initials}

          </div>


          <div className="min-w-0 flex-1">

            {comment.is_deleted ? (

              // Hide deleted content and author information.

              <p className="text-sm italic text-gray-400">
                [Comment deleted]
              </p>

            ) : (

              <>

                {/* Display the resident's name and date. */}

                <div className="flex flex-wrap items-center gap-2">

                  <span className="text-sm font-semibold text-gray-900">

                    {comment.author_name}

                  </span>

                  {comment.is_own_comment && (

                    <span className="text-xs text-gray-400">
                      You
                    </span>

                  )}

                  <span className="text-xs text-gray-400">

                    {formatCommentDate(comment.created_at)}

                  </span>

                </div>


                {/* Display the editing form if selected. */}

                {editingId === comment.comment_id ? (

                  <div className="mt-2 space-y-2">

                    <textarea
                      aria-label="Edit comment"
                      value={editBody}
                      maxLength={2000}
                      rows={3}
                      disabled={busy}
                      onChange={(event) =>
                        setEditBody(event.target.value)
                      }
                      className="w-full rounded-lg border border-gray-300 p-2 text-sm text-gray-900"
                    />

                    <div className="flex justify-end gap-2">

                      <button
                        type="button"
                        disabled={busy}
                        onClick={() => {
                          setEditingId(null);
                          setEditBody("");
                        }}
                        className="rounded-lg px-3 py-1.5 text-xs text-gray-600 hover:bg-gray-100"
                      >
                        Cancel
                      </button>

                      <button
                        type="button"
                        disabled={busy || !editBody.trim()}
                        onClick={handleSaveEdit}
                        className="rounded-lg bg-teal-700 px-3 py-1.5 text-xs text-white disabled:opacity-50"
                      >
                        Save
                      </button>

                    </div>

                  </div>

                ) : (

                  <>

                    {/* Display the comment content. */}

                    <p className="mt-1 whitespace-pre-wrap break-words text-sm leading-relaxed text-gray-700">

                      {comment.body}

                    </p>


                    {/* Display available comment actions. */}

                    <div className="mt-2 flex items-center gap-4">

                      <button
                        type="button"
                        disabled={busy}
                        onClick={() => setReplyTo(comment)}
                        className="text-xs font-medium text-teal-700 hover:underline"
                      >
                        Reply
                      </button>

                      {comment.is_own_comment && (

                        <>

                          <button
                            type="button"
                            disabled={busy}
                            onClick={() =>
                              startEditing(comment)
                            }
                            className="text-xs text-gray-500 hover:underline"
                          >
                            Edit
                          </button>

                          <button
                            type="button"
                            disabled={busy}
                            onClick={() =>
                              handleDelete(comment.comment_id)
                            }
                            className="text-xs text-red-600 hover:underline"
                          >
                            Delete
                          </button>

                        </>

                      )}

                    </div>

                  </>

                )}

              </>

            )}

          </div>

        </div>


        {/* Display replies without excessive indentation. */}

        {replies.map((reply) =>
          renderComment(reply, depth + 1)
        )}

      </div>

    );

  }


  // Display the comments interface.

  return (

    <section className="rounded-2xl border border-gray-200 bg-white p-5 shadow-sm">

      {/* Display the comments heading. */}

      <div className="flex items-center justify-between border-b border-gray-100 pb-3">

        <h2 className="font-semibold text-gray-900">

          Comments ({activeCommentCount})

        </h2>

        <button
          type="button"
          aria-label="Close comments"
          onClick={onClose}
          className="rounded-lg px-3 py-1 text-xl text-gray-500 hover:bg-gray-100"
        >
          ×
        </button>

      </div>


      {/* Display loading and empty states. */}

      {loading ? (

        <p className="py-6 text-center text-sm text-gray-500">
          Loading comments...
        </p>

      ) : (

        <div className="max-h-[500px] overflow-y-auto py-2">

          {activeCommentCount === 0 && (

            <p className="py-6 text-center text-sm text-gray-500">
              No comments yet. Start the conversation!
            </p>

          )}

          {rootComments.map((comment) =>
            renderComment(comment)
          )}

        </div>

      )}


      {/* Display errors. */}

      {error && (

        <p
          role="alert"
          className="my-3 rounded-lg bg-red-50 p-3 text-sm text-red-700"
        >

          {error}

        </p>

      )}


      {/* Display the new comment form. */}

      <div className="space-y-3 border-t border-gray-100 pt-4">

        {/* Identify the resident receiving a reply. */}

        {replyTo && (

          <div className="flex items-center justify-between rounded-lg bg-teal-50 px-3 py-2">

            <span className="text-xs text-teal-800">

              Replying to {replyTo.author_name}

            </span>

            <button
              type="button"
              aria-label="Cancel reply"
              disabled={busy}
              onClick={() => setReplyTo(null)}
              className="text-lg text-teal-700"
            >
              ×
            </button>

          </div>

        )}


        <textarea
          aria-label="Write a comment"
          placeholder={
            replyTo
              ? "Write a reply..."
              : "Write a comment..."
          }
          value={body}
          maxLength={2000}
          rows={3}
          disabled={busy || loading}
          onChange={(event) =>
            setBody(event.target.value)
          }
          className="w-full resize-y rounded-lg border border-gray-300 p-3 text-sm text-gray-900"
        />


        <div className="flex items-center justify-between">

          <span className="text-xs text-gray-400">

            {body.length.toLocaleString()} / 2,000

          </span>

          <button
            type="button"
            disabled={busy || loading || !body.trim()}
            onClick={handleSubmit}
            className="rounded-lg bg-teal-700 px-4 py-2 text-sm font-medium text-white hover:bg-teal-800 disabled:opacity-50"
          >

            {busy
              ? "Saving..."
              : replyTo
                ? "Post reply"
                : "Post comment"}

          </button>

        </div>

      </div>

    </section>

  );

}
