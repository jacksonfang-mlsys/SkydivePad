# Contributing to SkydivePad

Thanks for helping. Ideas, bug reports and pull requests are all welcome, in English or Chinese.

## Reporting a problem

Include what you said, which app was in front, your iPad model and iPadOS version, and the lines from
**Activity** in the app. Remove anything personal from logs and screenshots before posting.

## Sending a change

1. Fork the repository and create a branch.
2. Build and install with the steps in the [README](README.md#install).
3. Run `app/build_gallery.sh`, then `python3 host/gallery_test.py 260` (no model, no cost).
4. Open a pull request saying what changed and how you tried it.

Keep contributions compatible with Apache-2.0: do not paste in code under AGPL or other incompatible licenses.
Never commit API keys, device identifiers or signing settings.
