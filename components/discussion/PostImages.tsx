
"use client";

import { useEffect, useState } from "react";

import type { PostImage } from "@/lib/discussion/posts";

import {
  getPostImageUrl,
  releasePostImageUrl,
} from "@/lib/discussion/images";


// Define the information needed to display photos.

type PostImagesProps = {
  images: PostImage[];
};


// Display one private photo.

function PrivatePostImage({
  image,
  onOpen,
}: {
  image: PostImage;
  onOpen: (url: string) => void;
}) {

  const [url, setUrl] = useState<string | null>(null);

  const [failed, setFailed] = useState(false);


  // Retrieve the photo using the resident's
  // authenticated Supabase session.

  useEffect(() => {

    let cancelled = false;

    let temporaryUrl: string | null = null;

    async function loadPhoto() {

      try {

        const result = await getPostImageUrl(
          image.storage_path
        );

        // Release the photo if the component
        // was removed before loading finished.

        if (cancelled) {

          releasePostImageUrl(result);

          return;

        }

        temporaryUrl = result;

        setUrl(result);

      } catch {

        if (!cancelled) {

          setFailed(true);

        }

      }

    }

    loadPhoto();


    // Release browser memory when the photo
    // is no longer displayed.

    return () => {

      cancelled = true;

      if (temporaryUrl) {

        releasePostImageUrl(temporaryUrl);

      }

    };

  }, [image.storage_path]);


  // Display a message if the photo is unavailable.

  if (failed) {

    return (

      <div className="flex aspect-video items-center justify-center rounded-xl bg-gray-100 text-sm text-gray-500">
        Photo unavailable
      </div>

    );

  }


  // Display a placeholder while loading.

  if (!url) {

    return (

      <div className="aspect-video animate-pulse rounded-xl bg-gray-100" />

    );

  }


  // Display the photo and allow residents
  // to open a larger version.

  return (

    <button
      type="button"
      onClick={() => onOpen(url)}
      aria-label="Enlarge photo"
      className="block w-full overflow-hidden rounded-xl bg-gray-100"
    >

      <img
        src={url}
        alt={image.alt_text || "Community post photo"}
        className="max-h-96 w-full object-contain"
        onError={() => setFailed(true)}
      />

    </button>

  );

}


// Display all photos attached to a post.

export default function PostImages({
  images,
}: PostImagesProps) {

  // Track the photo currently being enlarged.

  const [selectedUrl, setSelectedUrl] =
    useState<string | null>(null);


  // Allow residents to close the enlarged
  // photo using the Escape key.

  useEffect(() => {

    if (!selectedUrl) return;

    function handleKeyDown(event: KeyboardEvent) {

      if (event.key === "Escape") {

        setSelectedUrl(null);

      }

    }

    window.addEventListener("keydown", handleKeyDown);

    return () => {

      window.removeEventListener(
        "keydown",
        handleKeyDown
      );

    };

  }, [selectedUrl]);


  // Do not display anything for text-only posts.

  if (images.length === 0) return null;


  // Arrange photos in their original display order.

  const sortedImages = [...images].sort(
    (a, b) => a.display_order - b.display_order
  );


  return (

    <>

      {/* Display one photo or a grid of photos. */}

      <div
        className={
          images.length === 1
            ? "mt-3"
            : "mt-3 grid grid-cols-2 gap-2"
        }
      >

        {sortedImages.map((image) => (

          <PrivatePostImage
            key={`${image.id}:${image.storage_path}`}
            image={image}
            onOpen={setSelectedUrl}
          />

        ))}

      </div>


      {/* Display the selected photo at a larger size. */}

      {selectedUrl && (

        <div
          role="dialog"
          aria-modal="true"
          aria-label="Enlarged community photo"
          onClick={() => setSelectedUrl(null)}
          className="fixed inset-0 z-[100] flex items-center justify-center bg-black/90 p-4"
        >

          {/* Close the enlarged photo. */}

          <button
            type="button"
            autoFocus
            aria-label="Close photo"
            onClick={() => setSelectedUrl(null)}
            className="absolute right-5 top-5 flex h-10 w-10 items-center justify-center rounded-full bg-white/20 text-2xl text-white"
          >
            ×
          </button>


          {/* Display the enlarged photo. */}

          <img
            src={selectedUrl}
            alt="Enlarged community post photo"
            onClick={(event) => event.stopPropagation()}
            className="max-h-[85vh] max-w-full rounded-lg object-contain"
          />

        </div>

      )}

    </>

  );

}
