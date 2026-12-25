# Third-party parts and their terms

OpenClick's own code is MIT (see `LICENSE`). These parts have their own terms.

## Offline voices: Supertonic 3 by Supertone

The voices are not part of OpenClick or this repository. They are downloaded, unchanged, from the
[sherpa-onnx releases](https://github.com/k2-fsa/sherpa-onnx/releases/tag/tts-models) when you ask for them in Settings.

They are under the BigScience Open RAIL-M licence (`Supertonic-LICENSE.txt`, included with the app). **By
downloading or using the voices in OpenClick you agree to that licence, including paragraph 5 and the use
restrictions in its Attachment A.** If you pass the voices on, you must pass on the same licence and restrictions.
You may not use them, or anything derived from them:

- (a) in any way that violates any applicable national, federal, state, local or international law or regulation;
- (b) for the purpose of exploiting, harming or attempting to exploit or harm minors in any way;
- (c) to generate or disseminate verifiably false information and/or content with the purpose of harming others;
- (d) to generate or disseminate personal identifiable information that can be used to harm an individual;
- (e) to generate or disseminate information and/or content, and place it in any context, without expressly and
  intelligibly disclaiming that it is machine generated;
- (f) to defame, disparage or otherwise harass others;
- (g) to impersonate or attempt to impersonate others without their consent;
- (h) for fully automated decision making that adversely impacts an individual's legal rights or otherwise creates
  or modifies a binding, enforceable obligation;
- (i) for any use intended to, or which has the effect of, discriminating against or harming individuals or groups
  based on online or offline social behavior or known or predicted personal or personality characteristics;
- (j) to exploit any of the vulnerabilities of a specific group of persons based on their age, social, physical or
  mental characteristics, in order to materially distort the behavior of a person pertaining to that group in a
  manner that causes or is likely to cause that person or another person physical or psychological harm;
- (k) for any use intended to, or which has the effect of, discriminating against individuals or groups based on
  legally protected characteristics or categories;
- (l) to provide medical advice and medical results interpretation;
- (m) to generate or disseminate information for the purpose to be used for administration of justice, law
  enforcement, immigration or asylum processes.

If this list and the licence differ, the licence applies. **The voices are made by a computer**, not by a person.

Supertonic's code is MIT, Copyright (c) Supertone Inc.

## Voice runner

- [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx) 2.0.4, Apache License 2.0
  (`Vendor/sherpa-onnx/LICENSE-sherpa-onnx.txt`). `libsherpa-onnx-c-api.dylib` is from the npm package
  `sherpa-onnx-darwin-arm64` and `c-api.h` from the project's `v2.0.4` tag, both unchanged (the app's build re-signs the library).
- [ONNX Runtime](https://github.com/microsoft/onnxruntime), from the same npm package. MIT License,
  Copyright (c) Microsoft Corporation; its own parts are listed in its
  [ThirdPartyNotices](https://github.com/microsoft/onnxruntime/blob/main/ThirdPartyNotices.txt).

  Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated
  documentation files (the "Software"), to deal in the Software without restriction, including without limitation the
  rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to
  permit persons to whom the Software is furnished to do so, subject to the following conditions: The above copyright
  notice and this permission notice shall be included in all copies or substantial portions of the Software. THE
  SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE
  WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS
  OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR
  OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.

## Voice matching

`wespeaker_v2`, CC BY 4.0: see "Only your voice" in the README.
