# frozen_string_literal: true

# How uploaded pictures are resized. Every named variant is saved as WebP; all the frames of an animated
# GIF are loaded, so its variants stay animated. Only the types in RESIZABLE_TYPES are resized: any other
# upload (SVG, ICO, HEIC, TIFF and the like) is served as it was uploaded.
#
# A variant keeps the picture's shape (resize_to_limit) and the page crops it to its box (object-fit or
# background-size cover): libvips cannot crop an animated image to a fixed box while keeping its frames.
module ImageVariants
  RESIZABLE_TYPES = %w[image/jpeg image/png image/webp image/gif].freeze
  WEBP = { format: :webp, saver: { quality: 80 }, loader: { n: -1 } }.freeze

  # The transformations of a WebP variant that fits within +width+ by +height+.
  def self.webp(width, height)
    { resize_to_limit: [width, height], **WEBP }
  end

  def self.resizable?(attachment)
    RESIZABLE_TYPES.include?(attachment.content_type)
  end

  # The attachment at the named variant size, or the attachment itself when its type is not resized.
  def self.at_size(attachment, variant)
    resizable?(attachment) ? attachment.variant(variant) : attachment
  end
end
