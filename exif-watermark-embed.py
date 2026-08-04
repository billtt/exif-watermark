import os
import sys
import subprocess
import exifread
import blend_modes
import numpy
import argparse
from datetime import datetime
from PIL import Image, ImageDraw, ImageFont, ExifTags


def get_date_taken(image_path):
    """Return the EXIF DateTimeOriginal string, or None if unavailable."""
    with Image.open(image_path) as img:
        exif_data = img._getexif()
    if not exif_data:
        return None
    for tag_id, value in exif_data.items():
        if ExifTags.TAGS.get(tag_id) == 'DateTimeOriginal':
            return value
    return None


def set_file_times_from_date(output_path, date_taken):
    """Set the file's modified/created times to the EXIF capture time."""
    if not date_taken or date_taken == 'Unknown':
        return
    try:
        dt = datetime.strptime(str(date_taken), "%Y:%m:%d %H:%M:%S")
    except ValueError:
        print(f"Could not parse capture time '{date_taken}' for {output_path}")
        return

    timestamp = dt.timestamp()
    os.utime(output_path, (timestamp, timestamp))

    # On macOS, also set the creation ("Content created") time via SetFile.
    try:
        subprocess.run(
            ["SetFile", "-d", dt.strftime("%m/%d/%Y %H:%M:%S"), output_path],
            check=True,
        )
    except (FileNotFoundError, subprocess.CalledProcessError):
        pass


def get_image_metadata(image_path):
    """Extract and return metadata from the specified image."""
    with Image.open(image_path) as img:
        exif_data = img._getexif()

        # Decode the EXIF data into a readable dictionary
        if exif_data is not None:
            exif = {
                ExifTags.TAGS[k]: v
                for k, v in exif_data.items()
                if k in ExifTags.TAGS
            }

            # Extract the metadata we're interested in
            metadata = {
                'ISO': exif.get('ISOSpeedRatings', '??'),
                'F-Value': exif.get('FNumber', (0, 0)),  # It's a tuple, e.g., (f, 1)
                'ExposureTime': exif.get('ExposureTime', (0, 0)),  # It's a tuple, e.g., (1, 200)
                'Date Taken': exif.get('DateTimeOriginal', 'Unknown'),
                'Device Model': exif.get('Model', 'Unknown'),
                'Device Make': exif.get('Make', 'Unknown'),
                'Lens Model': exif.get('LensModel', 'Unknown'),  # Not all cameras save lens information
                'Focal Length': exif.get('FocalLength', '??'),
            }

            # If some values are tuples, convert them to a readable format
            if isinstance(metadata['F-Value'], tuple):
                metadata['F-Value'] = str(metadata['F-Value'][0] / metadata['F-Value'][1])

            return metadata
        else:
            print(f"No EXIF metadata found for {image_path}")
            return {}


def create_watermarked_image(input_path, output_path, metadata, no_exif, sig_size, center, paddings, date_taken):
    try:
        # Open the original image
        original = Image.open(input_path).convert('RGBA')
        signature = Image.open('sig.png')
        sig_width = int(max(original.width, original.height) * sig_size)
        sig_height = int(signature.height * sig_width / signature.width)
        signature = signature.resize((sig_width, sig_height), Image.LANCZOS)

        pad_sig_left = int(original.width * paddings['sig_left'])
        pad_sig_bottom = int(original.width * paddings['sig_bottom'])
        pad_exif_right = int(original.width * paddings['exif_right'])
        pad_exif_bottom = int(original.width * paddings['exif_bottom'])

        base_padding = int(original.width * 0.01)
        # the signature's edge paddings only apply when it is not centered
        sig_x = int(original.width / 2 - sig_width / 2) if center else base_padding + pad_sig_left

        watermark = Image.new('RGBA', (original.width, original.height))
        draw = ImageDraw.Draw(watermark)

        text_height = 0
        text_bottom_padding = 0

        # Extract the EXIF data from the original image
        exif_data = original.info.get('exif')

        if not no_exif:
            # Prepare the watermark text
            font_path = 'RobotoMono.ttf'  # make sure this path is correct for your system
            font_size = int(60 * original.width / 5120)  # adjust as necessary to fit your watermark size
            font = ImageFont.truetype(font_path, font_size)

            # Format the exposure time
            exposure_time = metadata["ExposureTime"]
            if exposure_time:
                exp_numerator, exp_denominator = exposure_time.numerator, exposure_time.denominator
            else:
                exp_numerator, exp_denominator = 0, 0

            if exp_denominator == 0:
                exposure = 'Unknown'
            elif exp_numerator == 1:
                exposure = f"{exp_numerator}/{exp_denominator}"
            else:
                exposure = f"{exp_numerator / exp_denominator:.1f}"

            # Define the text content
            text = (
                f"{metadata['Device Model']} + {metadata['Lens Model']}  |  "
                + f"{int(metadata['Focal Length'])}mm, iso{metadata['ISO']}, f/{metadata['F-Value']}, {exposure}s"
            )

            # Calculate text size
            left, top, right, bottom = draw.textbbox((0, 0), text, font=font)
            text_width = right - left
            text_height = bottom - top
            text_right_padding = int(font_size / 5)
            text_bottom_padding = int(text_height * 0.7)

            # Calculate the x, y coordinates of the text
            if center:
                x = int((watermark.width - text_width) / 2)
            else:
                x = watermark.width - text_width - text_right_padding - pad_exif_right
            y = watermark.height - text_height - text_bottom_padding - pad_exif_bottom

            # Add the text to the watermark template
            draw.text((x, y), text, font=font, fill=(128, 128, 128, 128))

        sig_y = original.height - sig_height - base_padding - (0 if center else pad_sig_bottom)
        if center and not no_exif:
            # keep the signature above the text as the text moves up with the padding
            sig_y -= (text_height + text_bottom_padding + pad_exif_bottom)

        watermark.paste(signature, (sig_x, sig_y), signature if signature.mode == 'RGBA' else None)

        bg = numpy.array(original).astype(float)
        fg = numpy.array(watermark).astype(float)
        blended = blend_modes.addition(bg, fg, 0.6)
        output = Image.fromarray(numpy.uint8(blended)).convert('RGB')

        # Save the final image
        output.save(output_path, quality=95, exif=exif_data)

        # Match the output file's timestamps to the EXIF capture time
        set_file_times_from_date(output_path, date_taken)

    except Exception as e:
        print(f"An error occurred: {e}")


def main(folder_path, no_exif, sig_size, center, paddings):
    for root, dirs, files in os.walk(folder_path):
        for file in files:
            if file.lower().endswith(".jpg") and not file.endswith("-sig.jpg"):
                input_path = os.path.join(root, file)

                # Extract metadata from the image
                metadata = None
                if not no_exif:
                    metadata = get_image_metadata(input_path)

                # Capture time is needed regardless of the --no-exif flag
                date_taken = get_date_taken(input_path)

                # Create a watermarked image with the metadata
                create_watermarked_image(input_path, input_path[:-4] + '-sig.jpg', metadata, no_exif, sig_size, center, paddings, date_taken)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Image watermarking script")
    parser.add_argument("directory", help="Directory containing images to process")
    parser.add_argument("--no-exif", action="store_true", help="Do not add EXIF text to the watermark")
    parser.add_argument("--center", action="store_true", help="Center the signature")
    parser.add_argument("--size", type=float, default=0.15, help="Signature ratio (default: 0.15)")
    parser.add_argument("--padding", type=float, default=0.0,
                        help="Extra padding from the edges as a ratio of image width (default: 0); "
                             "applies to all four paddings below unless overridden; "
                             "for the signature it only applies when --center is not used")
    parser.add_argument("--padding-sig-left", type=float, default=None,
                        help="Signature left padding (default: --padding)")
    parser.add_argument("--padding-sig-bottom", type=float, default=None,
                        help="Signature bottom padding (default: --padding)")
    parser.add_argument("--padding-exif-right", type=float, default=None,
                        help="EXIF text right padding (default: --padding)")
    parser.add_argument("--padding-exif-bottom", type=float, default=None,
                        help="EXIF text bottom padding (default: --padding)")

    args = parser.parse_args()

    paddings = {
        'sig_left': args.padding_sig_left if args.padding_sig_left is not None else args.padding,
        'sig_bottom': args.padding_sig_bottom if args.padding_sig_bottom is not None else args.padding,
        'exif_right': args.padding_exif_right if args.padding_exif_right is not None else args.padding,
        'exif_bottom': args.padding_exif_bottom if args.padding_exif_bottom is not None else args.padding,
    }

    main(args.directory, args.no_exif, args.size, args.center, paddings)
