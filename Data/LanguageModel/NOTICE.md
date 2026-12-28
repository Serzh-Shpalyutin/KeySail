# KeySail frequency data — attribution

LanguageModel.json is a transformation of [FrequencyWords](https://github.com/hermitdave/FrequencyWords) by hermitdave, derived from [OPUS OpenSubtitles 2018](https://opus.nlpl.eu/OpenSubtitles2018), whose publisher specifies CC BY-SA 4.0 for the frequency-list content. Input URLs, pinned revision and SHA-256 checksums, attribution, change description and license are embedded in the JSON metadata. This transformed frequency and character-trigram dataset is also distributed under [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/); full license in LICENSE.txt. It contains aggregate counts, no subtitle texts and no user data. The generator script and application code are independent of the dataset license. 

## Context.ksx (local RU/EN evidence)

The additional word forms and inflection evidence are derived from Hermit Dave's [FrequencyWords](https://github.com/hermitdave/FrequencyWords#license), OPUS [OpenSubtitles](https://www.opensubtitles.org/), revision 525f9b560de45753a5ea01069454e72e9aa541c6. Inputs are the [English](https://github.com/hermitdave/FrequencyWords/blob/525f9b560de45753a5ea01069454e72e9aa541c6/content/2018/en/en_full.txt) and [Russian](https://github.com/hermitdave/FrequencyWords/blob/525f9b560de45753a5ea01069454e72e9aa541c6/content/2018/ru/ru_full.txt) full 2018 lists. Changes include alphabetic filtering, selection of less common entries, counting attested suffix variants, count clipping and binary indexing.

Word pair counts use only the [CC0 subset of Tatoeba](https://tatoeba.org/en/downloads), [sentences_CC0.tar.bz2](https://downloads.tatoeba.org/exports/sentences_CC0.tar.bz2), 26 December 2026 snapshot, [CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/). The table contains aggregate counts of repeated pairs from this public corpus.

The combined Context.ksx dataset and FrequencyWords-derived evaluation lists (tail.txt and continuations.txt) are distributed under [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/). See the included license text. The evaluation files pairs.txt and unseen.txt contain only CC0-derived pairs. See scripts/generate-context.py in the source package for the exact transformations and SHA-256 checksums of the inputs. No application input or private documents are used.

## Written.ksx

Independent spelling evidence from the same pinned Tatoeba CC0 sentence archive and training split used for the bigrams above. One document count per distinct normalized sentence and word, capped at 255. No sentence text is stored. Rebuild with `python3 scripts/generate-spelling.py /path/to/sentences_CC0.tar.bz2`. SHA-256 of Written.ksx is `1ec276abb556e15059e144c10809fa99277ef04323869ddbb0a1f597e5bfc97f`.
