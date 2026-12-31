
"use client";

import {
  useCallback,
  useEffect,
  useRef,
  useState,
} from "react";

import Link from "next/link";

import {
  getMyPrimaryCommunity,
  type CommunityMembership,
} from "@/lib/community/membership";

import {
  getCommunityFeed,
  type CommunityPost,
  type PostCategory,
} from "@/lib/discussion/posts";

import CreatePost from "@/components/discussion/CreatePost";

import PostCard from "@/components/discussion/PostCard";

import PostComments from "@/components/discussion/PostComments";


// Define the available feed filters.

type FeedFilter = "all" | PostCategory;

const filters: {
  value: FeedFilter;
  label: string;
}[] = [
  { value: "all", label: "All posts" },
  { value: "general", label: "General" },
  { value: "question", label: "Questions" },
  { value: "event", label: "Events" },
  { value: "recommendation", label: "Recommendations" },
];


// Define how many posts to load at a time.

const PAGE_SIZE = 20;


// Create the community home page.

export default function HomePage() {

  // Store the resident's verified community.

  const [community, setCommunity] =
    useState<CommunityMembership | null>(null);


  // Store community posts.

  const [posts, setPosts] =
    useState<CommunityPost[]>([]);


  // Track loading and error information.

  const [loading, setLoading] = useState(true);

  const [refreshing, setRefreshing] = useState(false);

  const [loadingMore, setLoadingMore] = useState(false);

  const [error, setError] = useState("");


  // Track whether additional posts are available.

  const [hasMore, setHasMore] = useState(false);


  // Track the selected category filter.

  const [filter, setFilter] =
    useState<FeedFilter>("all");


  // Track which post has its comments open.

  const [openCommentsId, setOpenCommentsId] =
    useState<string | null>(null);


  // Prevent older requests from replacing newer results.

  const requestId = useRef(0);


  // Convert errors into readable messages.

  function getErrorMessage(err: unknown): string {

    return typeof err === "object" &&
      err !== null &&
      "message" in err
      ? String(err.message)
      : "Unable to load your community.";

  }


  // Load the resident's community and initial feed.

  useEffect(() => {

    let cancelled = false;

    async function initializeFeed() {

      try {

        const membership =
          await getMyPrimaryCommunity();

        if (cancelled) return;

        setCommunity(membership);

        if (!membership) return;


        // Retrieve the newest community posts.

        const data = await getCommunityFeed(
          membership.community_id,
          PAGE_SIZE,
          0
        );

        if (cancelled) return;

        setPosts(data);

        setHasMore(data.length === PAGE_SIZE);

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

    initializeFeed();

    return () => {

      cancelled = true;

      requestId.current += 1;

    };

  }, []);


  // Refresh the feed after publishing, reacting,
  // editing, deleting, or commenting.

  const refreshFeed = useCallback(async () => {

    if (!community) return;

    const currentRequest = ++requestId.current;

    setRefreshing(true);

    setLoadingMore(false);

    setError("");

    try {

      const data = await getCommunityFeed(
        community.community_id,
        PAGE_SIZE,
        0
      );

      if (currentRequest !== requestId.current) {
        return;
      }

      setPosts(data);

      setHasMore(data.length === PAGE_SIZE);


      // Close comments if their post is no longer visible.

      setOpenCommentsId((current) => {

        if (
          current &&
          !data.some((post) => post.post_id === current)
        ) {

          return null;

        }

        return current;

      });

    } catch (err) {

      if (currentRequest === requestId.current) {

        // Clear previously loaded content if
        // community access cannot be confirmed.

        setPosts([]);

        setOpenCommentsId(null);

        setHasMore(false);

        setError(getErrorMessage(err));

      }

    } finally {

      if (currentRequest === requestId.current) {

        setRefreshing(false);

      }

    }

  }, [community]);


  // Load older community posts.

  async function loadMorePosts() {

    if (
      !community ||
      loadingMore ||
      refreshing ||
      !hasMore
    ) {

      return;

    }

    const currentRequest = ++requestId.current;

    setLoadingMore(true);

    setError("");

    try {

      const data = await getCommunityFeed(
        community.community_id,
        PAGE_SIZE,
        posts.length
      );

      if (currentRequest !== requestId.current) {
        return;
      }


      // Avoid displaying duplicate posts.

      setPosts((current) => {

        const existingIds = new Set(
          current.map((post) => post.post_id)
        );

        return [
          ...current,
          ...data.filter(
            (post) => !existingIds.has(post.post_id)
          ),
        ];

      });

      setHasMore(data.length === PAGE_SIZE);

    } catch (err) {

      if (currentRequest === requestId.current) {

        setPosts([]);

        setOpenCommentsId(null);

        setHasMore(false);

        setError(getErrorMessage(err));

      }

    } finally {

      if (currentRequest === requestId.current) {

        setLoadingMore(false);

      }

    }

  }


  // Filter the currently loaded community posts.

  const visiblePosts =
    filter === "all"
      ? posts
      : posts.filter(
          (post) => post.category === filter
        );


  // Open or close a post's comments.

  function toggleComments(postId: string) {

    setOpenCommentsId((current) =>
      current === postId ? null : postId
    );

  }


  // Display the initial loading screen.

  if (loading) {

    return (

      <main className="min-h-screen bg-gray-50 p-6">

        <p className="text-center text-sm text-gray-500">
          Loading your community...
        </p>

      </main>

    );

  }


  // Display an error if community loading failed.

  if (!community && error) {

    return (

      <main className="min-h-screen bg-gray-50 p-6">

        <div className="mx-auto max-w-xl rounded-2xl border border-gray-200 bg-white p-6 text-center">

          <p className="text-sm text-red-700">
            {error}
          </p>

          <button
            type="button"
            onClick={() => window.location.reload()}
            className="mt-4 rounded-lg bg-teal-700 px-4 py-2 text-sm text-white"
          >
            Try again
          </button>

        </div>

      </main>

    );

  }


  // Prevent access without verified residency.

  if (!community) {

    return (

      <main className="min-h-screen bg-gray-50 p-6">

        <div className="mx-auto max-w-xl rounded-2xl border border-gray-200 bg-white p-6 text-center">

          <h1 className="text-xl font-semibold text-gray-900">
            Welcome to Common Grounds
          </h1>

          <p className="mt-3 text-sm text-gray-500">
            Verify your residency to access your community.
          </p>

          <Link
            href="/profile"
            className="mt-5 inline-block rounded-lg bg-teal-700 px-4 py-2 text-sm font-medium text-white"
          >
            View residency status
          </Link>

        </div>

      </main>

    );

  }


  // Display the community discussion board.

  return (

    <main className="min-h-screen bg-gray-50">

      <div className="mx-auto max-w-3xl space-y-5 px-4 py-6 sm:px-6 sm:py-8">


        {/* Display the community heading. */}

        <header>

          <p className="mb-1 text-sm font-medium text-teal-700">
            Your community
          </p>

          <h1 className="text-2xl font-bold text-gray-900 sm:text-3xl">

            {community.community_name}

          </h1>

          <p className="mt-2 text-sm text-gray-500">
            Connect, share, and get to know your neighbors.
          </p>

        </header>


        {/* Display the post creation component. */}

        <CreatePost
          key={community.community_id}
          communityId={community.community_id}
          onPostCreated={refreshFeed}
        />


        {/* Display discussion board controls. */}

        <div className="flex items-center justify-between">

          <h2 className="text-lg font-semibold text-gray-900">
            Community discussion
          </h2>

          <button
            type="button"
            disabled={refreshing || loadingMore}
            onClick={refreshFeed}
            className="rounded-lg px-3 py-2 text-sm font-medium text-teal-700 hover:bg-teal-50 disabled:opacity-50"
          >

            {refreshing ? "Refreshing..." : "Refresh"}

          </button>

        </div>


        {/* Display category filters. */}

        <div className="flex gap-2 overflow-x-auto pb-2">

          {filters.map((item) => (

            <button
              key={item.value}
              type="button"
              aria-pressed={filter === item.value}
              onClick={() => setFilter(item.value)}
              className={`shrink-0 rounded-full px-4 py-2 text-sm font-medium transition-colors ${
                filter === item.value
                  ? "bg-teal-700 text-white"
                  : "border border-gray-200 bg-white text-gray-600 hover:bg-gray-100"
              }`}
            >

              {item.label}

            </button>

          ))}

        </div>


        {/* Display feed errors. */}

        {error && (

          <div
            role="alert"
            className="rounded-xl border border-red-200 bg-red-50 p-4 text-sm text-red-700"
          >

            {error}

          </div>

        )}


        {/* Display an empty community feed. */}

        {!error && posts.length === 0 && (

          <section className="rounded-2xl border border-gray-200 bg-white p-10 text-center shadow-sm">

            <div className="mx-auto mb-4 flex h-14 w-14 items-center justify-center rounded-full bg-teal-100 text-teal-700">

              <svg
                viewBox="0 0 24 24"
                fill="none"
                stroke="currentColor"
                strokeWidth="1.5"
                className="h-7 w-7"
              >
                <path d="M21 11.5a8.5 8.5 0 0 1-8.5 8.5 9 9 0 0 1-4-.9L3 21l1.9-5.5a9 9 0 0 1-.9-4A8.5 8.5 0 0 1 12.5 3h.5a8.5 8.5 0 0 1 8 8z" />
              </svg>

            </div>

            <h3 className="font-semibold text-gray-900">
              Start the conversation
            </h3>

            <p className="mt-2 text-sm text-gray-500">
              Be the first to share something with your neighbors.
            </p>

          </section>

        )}


        {/* Display an empty category filter. */}

        {!error &&
          posts.length > 0 &&
          visiblePosts.length === 0 && (

            <div className="rounded-xl border border-gray-200 bg-white p-6 text-center text-sm text-gray-500">

              No posts in this category among the currently loaded posts.

            </div>

          )}


        {/* Display community posts and comments. */}

        {visiblePosts.map((post) => (

          <div
            key={post.post_id}
            className="space-y-3"
          >

            <PostCard
              post={post}
              onPostChanged={refreshFeed}
              onOpenComments={toggleComments}
            />


            {/* Display comments below the selected post. */}

            {openCommentsId === post.post_id && (

              <PostComments
                key={post.post_id}
                postId={post.post_id}
                onClose={() => setOpenCommentsId(null)}
                onCommentsChanged={refreshFeed}
              />

            )}

          </div>

        ))}


        {/* Allow residents to load older posts. */}

        {hasMore && (

          <button
            type="button"
            disabled={loadingMore || refreshing}
            onClick={loadMorePosts}
            className="w-full rounded-xl border border-gray-200 bg-white py-3 text-sm font-medium text-teal-700 hover:bg-teal-50 disabled:opacity-50"
          >

            {loadingMore
              ? "Loading posts..."
              : "Load more posts"}

          </button>

        )}

      </div>

    </main>

  );

}
