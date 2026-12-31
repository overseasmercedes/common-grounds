-- Create the private storage bucket for community post photos.
-- Limit each uploaded photo to 5 MB.
-- Only allow supported image formats.

insert into storage.buckets (
    id,
    name,
    public,
    file_size_limit,
    allowed_mime_types
)

values (
    'post-images',
    'post-images',
    false,
    5242880,
    array[
        'image/jpeg',
        'image/png',
        'image/webp'
    ]
)

on conflict (id) do nothing;