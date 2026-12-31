
import { createClient } from "@/lib/supabase/client";


// Define the photo upload limits.

export const MAX_POST_IMAGES = 5;

const MAX_IMAGE_SIZE = 5 * 1024 * 1024;

const MAX_ORIGINAL_SIZE = 30 * 1024 * 1024;

const MAX_IMAGE_DIMENSION = 1920;

const IMAGE_BUCKET = "post-images";


// Define the photo formats residents can select.

export const ACCEPTED_IMAGE_TYPES =
  "image/jpeg,image/png,image/webp,image/heic,image/heif,.heic,.heif";


// Load an image so the browser can process it.

async function loadImage(
  blob: Blob
): Promise<HTMLImageElement> {

  const url = URL.createObjectURL(blob);

  try {

    const image = new Image();

    image.src = url;

    await image.decode();

    return image;

  } finally {

    URL.revokeObjectURL(url);

  }
}


// Convert a canvas into a compressed JPEG.

function canvasToBlob(
  canvas: HTMLCanvasElement,
  quality: number
): Promise<Blob> {

  return new Promise((resolve, reject) => {

    canvas.toBlob(
      (blob) => {

        if (!blob) {

          reject(new Error("Unable to process this photo."));

          return;

        }

        resolve(blob);

      },
      "image/jpeg",
      quality
    );

  });
}


// Convert and compress a selected photo.

export async function preparePostImage(
  file: File
): Promise<Blob> {

  // Prevent extremely large files from
  // overwhelming the resident's device.

  if (file.size > MAX_ORIGINAL_SIZE) {

    throw new Error(
      "Please select a photo smaller than 30 MB."
    );

  }


  // Identify iPhone HEIC and HEIF photos.

  const isHeic =
    /image\/(heic|heif)(-sequence)?$/i.test(file.type) ||
    /\.(heic|heif)$/i.test(file.name);


  // Confirm the selected file is supported.

  const isSupported =
    isHeic ||
    ["image/jpeg", "image/png", "image/webp"]
      .includes(file.type) ||
    /\.(jpe?g|png|webp)$/i.test(file.name);

  if (!isSupported) {

    throw new Error(
      "Please select a JPEG, PNG, WebP, HEIC, or HEIF photo."
    );

  }


  // Try opening the photo directly in the browser.

  let image: HTMLImageElement;

  try {

    image = await loadImage(file);

  } catch {

    // Convert HEIC photos when the browser
    // cannot open them directly.

    if (!isHeic) {

      throw new Error("Unable to open this photo.");

    }

    try {

      // Load the converter only when needed.

      const heic2any = (await import("heic2any")).default;

      const converted = await heic2any({
        blob: file,
        toType: "image/jpeg",
        quality: 0.9,
      });

      const convertedImage = Array.isArray(converted)
        ? converted[0]
        : converted;

      image = await loadImage(convertedImage);

    } catch {

      throw new Error(
        "Unable to convert this iPhone photo. Please try another image."
      );

    }

  }


  // Resize large photos while preserving
  // their original proportions.

  const scale = Math.min(
    1,
    MAX_IMAGE_DIMENSION /
      Math.max(image.naturalWidth, image.naturalHeight)
  );

  const canvas = document.createElement("canvas");

  canvas.width = Math.max(
    1,
    Math.round(image.naturalWidth * scale)
  );

  canvas.height = Math.max(
    1,
    Math.round(image.naturalHeight * scale)
  );

  const context = canvas.getContext("2d");

  if (!context) {

    throw new Error("Unable to process this photo.");

  }


  // Use a white background for transparent images.

  context.fillStyle = "#ffffff";

  context.fillRect(
    0,
    0,
    canvas.width,
    canvas.height
  );


  // Redraw the image.
  // This removes original embedded metadata,
  // including EXIF GPS location information.

  context.drawImage(
    image,
    0,
    0,
    canvas.width,
    canvas.height
  );


  // Compress the photo while maintaining good quality.

  let quality = 0.85;

  let compressed = await canvasToBlob(canvas, quality);

  while (
    compressed.size > MAX_IMAGE_SIZE &&
    quality > 0.4
  ) {

    quality -= 0.1;

    compressed = await canvasToBlob(canvas, quality);

  }


  // Confirm the photo meets the storage limit.

  if (compressed.size > MAX_IMAGE_SIZE) {

    throw new Error(
      "This photo is too large after compression."
    );

  }

  return compressed;

}


// Process and upload a photo to private storage.

export async function uploadPostImage(
  file: File
): Promise<string> {

  const supabase = createClient();


  // Identify the signed-in resident.

  const {
    data: { user },
    error: userError,
  } = await supabase.auth.getUser();

  if (userError || !user) {

    throw new Error("You must be signed in.");

  }


  // Convert and compress the selected photo.

  const processedImage = await preparePostImage(file);


  // Generate a unique filename inside
  // the resident's private storage folder.

  const storagePath =
    `${user.id}/${crypto.randomUUID()}.jpg`;


  // Upload the processed photo.

  const { error } = await supabase.storage
    .from(IMAGE_BUCKET)
    .upload(storagePath, processedImage, {
      contentType: "image/jpeg",
      cacheControl: "0",
      upsert: false,
    });

  if (error) throw error;


  // Return the path used when publishing the post.

  return storagePath;

}


// Retrieve a private photo for display.
// The interface must release the returned URL
// when the photo is no longer displayed.

export async function getPostImageUrl(
  storagePath: string
): Promise<string> {

  const supabase = createClient();

  const { data, error } = await supabase.storage
    .from(IMAGE_BUCKET)
    .download(storagePath);

  if (error) throw error;

  return URL.createObjectURL(data);

}


// Release a temporary photo URL from browser memory.

export function releasePostImageUrl(
  url: string
): void {

  URL.revokeObjectURL(url);

}
