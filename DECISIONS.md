# Architectural Decisions

The principles this project holds to. Changing one is a deliberate decision,
not a side effect of other work. Code comments refer to them by number.

1. **Traditional Chinese, Taiwan usage, is the target output.**
   Not Simplified Chinese, and not Hong Kong or Mainland vocabulary.

2. **Transcription accuracy and timestamp accuracy are separate problems,
   and may use separate components.**
   GPT Transcribe provides the text; forced alignment provides the timing.

3. **Timestamp data is source data.**
   It is never silently recalculated after editing. Splitting or merging
   captions preserves the existing timing rather than deriving new
   timestamps.

4. **The output is a standard SRT file.**
   Styling, animation and rendering belong to video editing apps.

5. **Keep the project simple and local-first.**
   No database, account or server.

6. **Each milestone is tested before the next one starts.**

7. **Projects and the glossary are stored on the device only.**
   There is no account and no sync. (The retired web app stored them per
   user in a hosted database.)

8. **OpenAI API keys belong to the user.**
   Each user enters their own key. It is kept in the iOS Keychain on that
   device and sent only to OpenAI.

9. **The app runs the pipeline on the phone, with the same models as the
   original Python pipeline (December 2026).**
   - The models are converted to Core ML unchanged
     ([convert_models.py](tools/parity/convert_models.py)).
   - The Python logic around them and the web editor's timing-preserving
     edits are ported to Swift
     ([SiongHoCore](ios/Packages/SiongHoCore)) and checked against answers
     from the original code.
   - Matching the original pipeline's quality is the bar. A different
     model, alignment method or word segmenter is a deliberate decision,
     not an optimisation.
   - The alignment model is full precision and CKIP is 16-bit, because
     each matched the Python pipeline exactly at that precision.
