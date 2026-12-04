"""Creator Camera copies each take to the person's ASKODOX account under a title and finds it again by that title to
post it (lib/features/creator_camera/creator_library.dart askodoxCreatorTitle). The upload route hides phone-like digit
runs in titles, so the title shape must pass through untouched."""
from app.services import pii_mask


def test_creator_video_title_is_not_hidden_as_a_phone_number():
    for title in ("Creator video 4 Dec 2026 09:20:33", "Creator video 31 Oct 2026 23:59:59"):
        assert pii_mask.mask_sensitive(title) == title
    # The old shape was cut: why the month is a word.
    assert pii_mask.mask_sensitive("Creator video 2026-12-04 09:20:33") != "Creator video 2026-12-04 09:20:33"
