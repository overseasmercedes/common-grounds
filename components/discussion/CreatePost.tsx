
"use client";

import { useRef, useState, useEffect } from "react";

import {
  publishPost,
  type PostCategory,
} from "@/lib/discussion/posts";

import {
  uploadPostImage,
  MAX_POST_IMAGES,
  ACCEPTED_IMAGE_TYPES,
} from "@/lib/discussion/images";


// Define the information this component receives.

type CreatePostProps = {
  communityId: string;
  onPostCreated: () => void;
};


// Define a selected photo and its temporary preview.

type SelectedPhoto = {
  id: string;
  file: File;
  previewUrl: string;
  storagePath?: string;
};


// Create the post creation component.

export default function CreatePost({
  communityId,
  onPostCreated,
}: CreatePostProps) {

  // Store the post information.

  const [expanded, setExpanded] = useState(false);

  const [category, setCategory] =
    useState<PostCategory>("general");

  const [title, setTitle] = useState("");

  const [body, setBody] = useState("");

  const [photos, setPhotos] =
    useState<SelectedPhoto[]>([]);

  const [publishing, setPublishing] = useState(false);

  const [error, setError] = useState("");

  const [status, setStatus] = useState("");


  // Keep track of the hidden photo selection input.

  const fileInputRef = useRef<HTMLInputElement>(null);


  // Track temporary photo URLs so they can be released.

  const previewUrls = useRef<Set<string>>(new Set());

  useEffect(() => {

    const urls = previewUrls.current;

    return () => {

      urls.forEach((url) => URL.revokeObjectURL(url));

      urls.clear();

    };

  }, []);


  // Add selected photos to the post.

  function addPhotos(files: FileList | null) {

    if (!files || publishing) return;

    setError("");

    const remaining = MAX_POST_IMAGES - photos.length;

    if (files.length > remaining) {

      setError("You can attach up to five photos.");

    }

    const newPhotos = Array.from(files)
      .slice(0, remaining)
      .map((file) => {

        const previewUrl = URL.createObjectURL(file);

        previewUrls.current.add(previewUrl);

        return {
          id: crypto.randomUUID(),
          file,
          previewUrl,
        };

      });

    setPhotos((current) => [...current, ...newPhotos]);

    // Allow the same file to be selected again later.

    if (fileInputRef.current) {

      fileInputRef.current.value = "";

    }

  }


  // Remove a selected photo before publishing.

  function removePhoto(photoId: string) {

    const photo = photos.find(
      (item) => item.id === photoId
    );

    if (photo) {

      URL.revokeObjectURL(photo.previewUrl);

      previewUrls.current.delete(photo.previewUrl);

    }

    setPhotos((current) =>
      current.filter((item) => item.id !== photoId)
    );

  }


  // Clear the form after publishing or cancelling.

  function resetForm() {

    previewUrls.current.forEach(
      (url) => URL.revokeObjectURL(url)
    );

    previewUrls.current.clear();

    setCategory("general");

    setTitle("");

    setBody("");

    setPhotos([]);

    setError("");

    setStatus("");

    setExpanded(false);

  }


  // Publish the post and its attached photos.

  async function handlePublish() {

    if (publishing) return;

    setError("");

    // Prevent empty posts.

    if (!body.trim() && photos.length === 0) {

      setError("Add some text or a photo.");

      return;

    }

    setPublishing(true);

    try {

      const imagePaths: string[] = [];

      // Upload each selected photo.

      for (let i = 0; i < photos.length; i++) {

        setStatus(
          `Uploading photo ${i + 1} of ${photos.length}...`
        );

        const photo = photos[i];

        // Reuse an uploaded photo if publishing
        // previously failed.

        const path =
          photo.storagePath ??
          await uploadPostImage(photo.file);

        imagePaths.push(path);

        setPhotos((current) =>
          current.map((item) =>
            item.id === photo.id
              ? { ...item, storagePath: path }
              : item
          )
        );

      }


      // Save the post after all photos are uploaded.

      setStatus("Publishing your post...");

      await publishPost({
        communityId,
        category,
        title: title.trim() || null,
        body: body.trim() || null,
        imagePaths,
      });


      // Clear the form and refresh the community feed.

      resetForm();

      onPostCreated();

    } catch (err) {

      const message =
        typeof err === "object" &&
        err !== null &&
        "message" in err
          ? String(err.message)
          : "Unable to publish your post.";

      setError(message);

    } finally {

      setPublishing(false);

      setStatus("");

    }

  }


  // Display the post creation interface.

  return (

    <section className="rounded-2xl border border-gray-200 bg-white p-5 shadow-sm">

      {!expanded ? (

        // Display the collapsed post creation box.

        <button
          type="button"
          onClick={() => setExpanded(true)}
          className="w-full rounded-xl border border-gray-200 bg-gray-50 px-4 py-3 text-left text-gray-500 hover:bg-gray-100"
        >
          Share something with your community...
        </button>

      ) : (

        // Display the expanded post creation form.

        <div className="space-y-4">

          <h2 className="text-lg font-semibold text-gray-900">
            Create a post
          </h2>


          {/* Select the post category. */}

          <div>

            <label
              htmlFor="post-category"
              className="mb-1 block text-sm font-medium text-gray-700"
            >
              Category
            </label>

            <select
              id="post-category"
              value={category}
              disabled={publishing}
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

          </div>


          {/* Enter an optional post title. */}

          <input
            type="text"
            aria-label="Post title"
            placeholder="Title (optional)"
            value={title}
            maxLength={150}
            disabled={publishing}
            onChange={(event) =>
              setTitle(event.target.value)
            }
            className="w-full rounded-lg border border-gray-300 px-3 py-2 text-gray-900"
          />


          {/* Enter the main post content. */}

          <textarea
            aria-label="Post content"
            placeholder="What's happening in your community?"
            value={body}
            maxLength={5000}
            rows={5}
            disabled={publishing}
            onChange={(event) =>
              setBody(event.target.value)
            }
            className="w-full resize-y rounded-lg border border-gray-300 p-3 text-gray-900"
          />

          <p className="text-right text-xs text-gray-400">
            {body.length.toLocaleString()} / 5,000
          </p>


          {/* Display selected photo previews. */}

          {photos.length > 0 && (

            <div className="grid grid-cols-2 gap-3 sm:grid-cols-3">

              {photos.map((photo) => (

                <div
                  key={photo.id}
                  className="relative overflow-hidden rounded-xl border border-gray-200 bg-gray-100"
                >

                  {/* HEIC photos may not preview
                      until they have been converted. */}

                  <div className="flex aspect-square items-center justify-center">

                    <span className="break-all p-3 text-center text-xs text-gray-500">
                      {photo.file.name}
                    </span>

                    <img
                      src={photo.previewUrl}
                      alt="Selected photo preview"
                      className="absolute inset-0 h-full w-full object-cover"
                      onError={(event) => {
                        event.currentTarget.style.display =
                          "none";
                      }}
                    />

                  </div>

                  <button
                    type="button"
                    aria-label="Remove photo"
                    disabled={publishing}
                    onClick={() => removePhoto(photo.id)}
                    className="absolute right-2 top-2 flex h-7 w-7 items-center justify-center rounded-full bg-black/70 text-white"
                  >
                    ×
                  </button>

                </div>

              ))}

            </div>

          )}


          {/* Hidden photo selection input. */}

          <input
            ref={fileInputRef}
            type="file"
            accept={ACCEPTED_IMAGE_TYPES}
            multiple
            disabled={publishing}
            onChange={(event) =>
              addPhotos(event.target.files)
            }
            className="hidden"
          />


          {/* Add photos to the post. */}

          <button
            type="button"
            disabled={
              publishing ||
              photos.length >= MAX_POST_IMAGES
            }
            onClick={() => fileInputRef.current?.click()}
            className="flex items-center gap-2 rounded-lg border border-teal-200 px-3 py-2 text-sm font-medium text-teal-700 hover:bg-teal-50 disabled:opacity-50"
          >

            <svg
              viewBox="0 0 24 24"
              fill="none"
              stroke="currentColor"
              strokeWidth="1.5"
              className="h-5 w-5"
            >
              <rect x="3" y="3" width="18" height="18" rx="3" />
              <circle cx="8.5" cy="8.5" r="1.5" />
              <path d="m21 15-5-5L5 21" />
            </svg>

            Add photos ({photos.length}/{MAX_POST_IMAGES})

          </button>


          {/* Display errors and publishing progress. */}

          {error && (

            <p
              role="alert"
              className="rounded-lg bg-red-50 p-3 text-sm text-red-700"
            >
              {error}
            </p>

          )}

          {status && (

            <p
              role="status"
              className="text-sm text-teal-700"
            >
              {status}
            </p>

          )}


          {/* Display the cancel and publish buttons. */}

          <div className="flex justify-end gap-3 border-t border-gray-100 pt-4">

            <button
              type="button"
              disabled={publishing}
              onClick={resetForm}
              className="rounded-lg px-4 py-2 text-sm font-medium text-gray-600 hover:bg-gray-100 disabled:opacity-50"
            >
              Cancel
            </button>

            <button
              type="button"
              disabled={
                publishing ||
                (!body.trim() && photos.length === 0)
              }
              onClick={handlePublish}
              className="rounded-lg bg-teal-700 px-5 py-2 text-sm font-medium text-white hover:bg-teal-800 disabled:opacity-50"
            >
              {publishing ? "Publishing..." : "Publish"}
            </button>

          </div>

        </div>

      )}

    </section>

  );

}
