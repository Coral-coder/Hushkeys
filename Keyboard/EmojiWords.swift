import Foundation

/// Curated emoji recommendations for common English words, slang, reactions, and multi-word phrases.
/// Used by both the suggestion bar and the emoji picker's search bar.
enum EmojiWords {
    /// Up to four curated emoji for a single `word` (as typed, then stemmed).
    static func emoji(for word: String) -> [String] {
        let key = normalize(word)
        guard !key.isEmpty, key.count <= 28 else { return [] }
        if let hit = wordTable[key] { return hit }
        for stem in stems(of: key) {
            if let hit = wordTable[stem] { return hit }
        }
        return []
    }

    /// Up to four curated emoji matching the trailing 3-word or 2-word phrase in `words`.
    static func emoji(forPhrase words: [String]) -> [String] {
        let clean = words.map(normalize).filter { !$0.isEmpty }
        guard clean.count >= 2 else { return [] }
        if clean.count >= 3 {
            let tri = clean.suffix(3).joined(separator: " ")
            if let hit = phraseTable[tri] { return hit }
        }
        let bi = clean.suffix(2).joined(separator: " ")
        if let hit = phraseTable[bi] { return hit }
        // Try stemming the last word of a 2-word phrase ("good mornings" -> "good morning", "red flags" -> "red flag").
        let head = clean[clean.count - 2]
        for tail in stems(of: clean[clean.count - 1]) {
            if let hit = phraseTable[head + " " + tail] { return hit }
        }
        return []
    }

    /// Emoji matching the end of a clause or sentence, looking back past trailing filler words
    /// ("I'm so tired right now" -> 🫩, "love you so much" -> ❤️, "happy birthday to you" -> 🎂).
    static func contextMatches(
        in words: [String],
        wordLookup: (String) -> [String] = emoji(for:),
        phraseLookup: ([String]) -> [String] = emoji(forPhrase:)
    ) -> [String] {
        let clean = words.map(normalize).filter { !$0.isEmpty }
        guard !clean.isEmpty else { return [] }

        func directAt(_ end: Int, allowWeakSingle: Bool) -> [String] {
            var out: [String] = []
            var seen = Set<String>()
            func add(_ list: [String]) {
                for e in list where seen.insert(e).inserted { out.append(e) }
            }
            let slice = Array(clean[0..<end])
            if slice.count >= 2 {
                add(phraseLookup(slice))
            }
            if let last = slice.last, last.count >= 2, allowWeakSingle || !weakLookbackWords.contains(last) {
                add(wordLookup(last))
            }
            return out
        }

        // 1. Always prefer a direct multi-word phrase ending at the cursor ("feel better soon", "for real").
        if clean.count >= 2 {
            let directPhrase = phraseLookup(clean)
            if !directPhrase.isEmpty { return directPhrase }
        }

        // 2. If the final word isn't a trailing filler word, return its direct single-word match.
        let lastWord = clean[clean.count - 1]
        let lastIsFiller = fillerTailWords.contains(lastWord)
        if !lastIsFiller, lastWord.count >= 2 {
            let directWord = wordLookup(lastWord)
            if !directWord.isEmpty { return directWord }
        }

        // 3. Look back past up to 3 trailing filler words (pronouns, intensifiers, time adverbs).
        var end = clean.count - 1
        var stepped = 0
        while end >= 1, stepped < 3 {
            let skipped = clean[end]
            guard fillerTailWords.contains(skipped) else { break }
            let hit = directAt(end, allowWeakSingle: false)
            if !hit.isEmpty { return hit }
            end -= 1
            stepped += 1
        }

        // 4. Standalone fallback when a filler word itself has a meaning ("you are pretty", "seriously?").
        if lastIsFiller, lastWord.count >= 2 {
            return wordLookup(lastWord)
        }
        return []
    }

    /// Curated emoji matching a search query (exact phrase/word matches first, then keyword prefix matches).
    /// Powers slang, synonym, and everyday-word search in the emoji panel ("coffee", "lol", "omw", "boba").
    static func search(_ query: String, limit: Int = 40) -> [String] {
        let rawWords = query.lowercased().split(whereSeparator: { $0.isWhitespace })
            .map { normalize(String($0)) }.filter { !$0.isEmpty }
        guard !rawWords.isEmpty else { return [] }
        var seen = Set<String>()
        var out: [String] = []
        func add(_ list: [String]) {
            for e in list where seen.insert(e).inserted {
                out.append(e)
                if out.count >= limit { return }
            }
        }
        if rawWords.count >= 2 {
            let joined = rawWords.joined(separator: " ")
            if let exact = phraseTable[joined] { add(exact) }
            add(emoji(forPhrase: rawWords))
            for (phrase, list) in phraseTable where phrase.hasPrefix(joined) || rawWords.allSatisfy({ phrase.contains($0) }) {
                add(list)
                if out.count >= limit { return out }
            }
        }
        if rawWords.count == 1, let q = rawWords.first {
            add(emoji(for: q))
            if q.count >= 2 && out.count < limit {
                for key in sortedWordKeys where key.hasPrefix(q) && key != q {
                    if let list = wordTable[key] { add(list) }
                    if out.count >= limit { return out }
                }
                for (phrase, list) in phraseTable where phrase.hasPrefix(q + " ") {
                    add(list)
                    if out.count >= limit { return out }
                }
            }
        } else if out.count < limit {
            for w in rawWords {
                add(emoji(for: w))
                if out.count >= limit { return out }
            }
        }
        return out
    }

    static func normalize(_ word: String) -> String {
        word.lowercased()
            .replacingOccurrences(of: "\u{2019}", with: "'")
            .trimmingCharacters(in: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "'")).inverted)
    }

    /// Simple guesses at the base word: dogs -> dog, parties -> party, boxes -> box, running -> run,
    /// baking -> bake, danced -> dance, happier -> happy, happiest -> happy.
    static func stems(of word: String) -> [String] {
        var out: [String] = []
        func add(_ s: String) { if s.count >= 2, s != word, !out.contains(s) { out.append(s) } }
        if word.hasSuffix("'s") { add(String(word.dropLast(2))) }
        if word.hasSuffix("ies"), word.count > 4 { add(String(word.dropLast(3)) + "y") }
        if word.hasSuffix("ves"), word.count > 4 {
            add(String(word.dropLast(3)) + "f")
            add(String(word.dropLast(3)) + "fe")
        }
        if word.hasSuffix("es"), word.count > 3 { add(String(word.dropLast(2))) }
        if word.hasSuffix("s"), !word.hasSuffix("ss"), word.count > 2 { add(String(word.dropLast())) }
        for suffix in ["ing", "ed", "er", "est"] where word.hasSuffix(suffix) && word.count > suffix.count + 2 {
            let base = String(word.dropLast(suffix.count))
            add(base)
            add(base + "e")
            if base.hasSuffix("i") { add(String(base.dropLast()) + "y") }
            // Doubled last letter: running -> run, stopped -> stop, bigger -> big.
            if base.count >= 3, let last = base.last, base.dropLast().last == last {
                add(String(base.dropLast()))
            }
        }
        if word.hasSuffix("ied"), word.count > 4 { add(String(word.dropLast(3)) + "y") }
        if word.hasSuffix("ly"), word.count > 4 {
            let base = String(word.dropLast(2))
            add(base)
            if base.hasSuffix("i") { add(String(base.dropLast()) + "y") }
        }
        return out
    }

    /// Everyday trailing pronouns, prepositions, intensifiers, and time adverbs that can follow a strong emoji word.
    static let fillerTailWords: Set<String> = [
        "i", "me", "my", "mine", "you", "your", "yours", "u", "ur", "ya",
        "we", "us", "our", "ours", "they", "them", "their", "he", "him", "his", "she", "her", "hers",
        "it", "its", "this", "that", "these", "those",
        "everyone", "everybody", "anyone", "anybody", "someone", "somebody",
        "everything", "anything", "something", "nothing", "all", "both",
        "guys", "yall", "y'all", "folks", "peeps", "bro", "dude", "man", "girl", "girls", "boys",
        "to", "for", "of", "in", "on", "at", "by", "with", "about", "from", "into", "over", "after", "before",
        "and", "or", "but", "so", "if", "then", "than", "as", "like", "just", "only", "even",
        "now", "rn", "atm", "today", "tonight", "tomorrow", "yesterday", "again", "yet", "still", "already",
        "always", "never", "ever", "here", "there", "too", "also", "either",
        "though", "tho", "honestly", "really", "truly", "very", "much", "more", "most", "lot", "lots",
        "super", "pretty", "quite", "kinda", "sorta", "literally", "actually", "seriously",
        "definitely", "totally", "absolutely", "completely", "basically", "probably", "mostly", "almost",
        "right", "well", "tbh", "ngl", "imo", "imho", "af", "asf", "btw", "a", "an", "the"
    ]

    /// Generic words that match when typed directly, but shouldn't trigger noisy lookback from earlier in a clause.
    private static let weakLookbackWords: Set<String> = [
        "why", "what", "how", "up", "down", "new", "see", "look", "top", "real",
        "first", "second", "third", "ok", "okay", "k", "kk", "yes", "no", "one"
    ]

    private static let wordTable: [String: [String]] = {
        var result: [String: [String]] = [:]
        for line in wordData.split(separator: "\n") {
            let parts = line.split(separator: " ", omittingEmptySubsequences: true)
            guard parts.count >= 2 else { continue }
            let emoji = parts.dropFirst().prefix(4).map(String.init)
            for word in parts[0].split(separator: ",") {
                let k = String(word)
                if result[k] == nil { result[k] = emoji }
            }
        }
        return result
    }()

    private static let sortedWordKeys: [String] = wordTable.keys.sorted()

    private static let phraseTable: [String: [String]] = {
        var result: [String: [String]] = [:]
        for line in phraseData.split(separator: "\n") {
            let halves = line.split(separator: "=", maxSplits: 1)
            guard halves.count == 2 else { continue }
            let emoji = halves[1].split(separator: " ", omittingEmptySubsequences: true).prefix(4).map(String.init)
            guard !emoji.isEmpty else { continue }
            for phrase in halves[0].split(separator: ",") {
                let k = phrase.trimmingCharacters(in: .whitespaces).lowercased()
                if !k.isEmpty, result[k] == nil { result[k] = emoji }
            }
        }
        return result
    }()

    /// Multi-word phrases: comma-separated phrases `=` space-separated emoji (up to 4).
    private static let phraseData = """
        good morning,mornin everyone,morning everyone = 🌅 ☀️ 😊 ☕
        good afternoon = 🌤️ 😊 ☕
        good evening = 🌇 🌆 ✨
        good night,night night,sweet dreams,sleep tight,sleep well = 🌙 😴 ✨ 🛏️
        happy birthday,happy bday = 🎂 🥳 🎉 🎈
        happy anniversary = 🥂 ❤️ 💍 ✨
        happy mothers day,happy mother's day = 💐 ❤️ 👩 🌸
        happy fathers day,happy father's day = 👔 ❤️ 👨 🏆
        happy friday,almost friday = 🎉 🍻 🥳 🙌
        happy weekend = 🎉 🛋️ ☀️ 😎
        merry christmas,merry xmas = 🎄 🎅 🎁 ✨
        happy halloween = 🎃 👻 🍬 🦇
        happy thanksgiving = 🦃 🍂 🥧 🧡
        happy new year,new year,new years = 🎆 🥳 🥂 ✨
        happy easter = 🐣 🐰 🌸 🥚
        happy valentines,valentines day = 💘 🌹 ❤️ 🥰
        thank you,thanks so much,thank u = 🙏 😊 🫶 ❤️
        you're welcome,your welcome,no problem,no worries = 😊 👍 🫶 ✨
        love you,i love you,love u,love ya = ❤️ 🥰 😘 💕
        miss you,i miss you,miss u,miss ya = 🥺 💕 🫂 💔
        sending love,lots of love,all my love = ❤️ 🫶 💕 ✨
        proud of you,so proud = 🥹 👏 🫶 🎉
        you got this,we got this = 💪 🔥 🙌 ✨
        have fun,have a blast = 🎉 😄 ✨ 🙌
        safe travels,drive safe,get home safe = 🚗 ✈️ 🛡️ 🫶
        feel better,feel better soon,get well,get well soon = 💐 🫂 ❤️‍🩹 💛
        hang in there,stay strong = 🫂 💪 ❤️ 🫶
        don't worry,dont worry,no stress,all good = 😌 👍 🫶 ✨
        take care,be safe,stay safe = 🫶 🤗 ❤️ 🛡️
        see you,see ya,see you soon,see ya soon,talk soon,catch you later = 👋 😊 💬 ✨
        be right back,be back soon,one sec,one second = ⏳ 👋 🏃
        on my way,on the way,almost there = 🏃 🚗 💨 📍
        running late = ⏰ 🏃 💨 😅
        high five = 🙌 👏 ✨
        fingers crossed,crossed fingers,wish me luck = 🤞 🍀 ✨ 🙏
        thumbs up = 👍 👌
        thumbs down = 👎 ❌
        red flag,red flags = 🚩 ⚠️ 😬
        green flag,green flags = 🟢 ✅ 💚
        side eye = 👀 😒 🤨
        best friend,best friends = 👯 🫶 💖 ✨
        work out,working out = 💪 🏋️ 🏃 🔥
        date night = 🥂 ❤️ 🕯️ ✨
        road trip = 🚗 🗺️ 🛣️ 🎶
        movie night = 🍿 🎬 🛋️ ✨
        game night = 🎮 🎲 🍕 🍻
        happy hour,girls night,boys night,night out = 🍸 🥂 🎉 🪩
        self care,treat yourself,spa day = 💆 🛁 🕯️ ✨
        good luck,break a leg = 🍀 🤞 ✨ 🌟
        my bad,so sorry,i'm sorry,im sorry = 😅 🙏 😔 🫶
        thank god,thank goodness = 🙏 😮‍💨 😌 ✨
        holy cow,oh my god,no way,no shot,shut up = 🤯 😱 😮 💀
        oh no,uh oh = 😬 😱 🤦 🫣
        hell yeah,let's go,lets go,lfgo,game on,let's do it,lets do it = 🔥 🙌 🎉 💪
        for real,real talk,so true,too true = 💯 🙌 🗣️ ✅
        no cap = 💯 🧢 🔥
        say less,on it = 🫡 💯 🔥 👍
        mind blown = 🤯 💥 ✨
        big hug,sending hugs,virtual hug = 🫂 🤗 ❤️ 🫶
        in love = 😍 🥰 💘 ❤️
        love that,love this = 😍 ❤️ 🔥 🙌
        yes please,sign me up = 🙌 🤩 ✅ 😊
        sounds good,looks good,looks great,works for me,count me in = 👍 👌 😊 ✅
        fair enough,makes sense = 🤷 👍 😌
        good job,great job,well done,nailed it,crushed it,killed it = 👏 🔥 🏆 🎉
        piece of cake,easy peasy = 🍰 😎 👌 ✨
        can't wait,cant wait,so excited,super excited = 🤩 🎉 🔥 ⏳
        so happy,over the moon = 😊 🥳 ✨ 🥹
        so sad,breaks my heart = 😢 🥺 💔 🫂
        made my day,best day,best day ever = 🥹 😊 ✨ 🎉
        worst day,rough day,long day,tough day = 😩 😮‍💨 🫂 🍷
        broken heart,heart broken = 💔 😭 ❤️‍🩹
        rolling eyes,eye roll = 🙄 😒 😑
        face palm = 🤦 😮‍💨
        mic drop = 🎤 ⬇️ 🔥 👏
        peace out = ✌️ 👋 😎
        chef's kiss,chefs kiss = 🤌 😘 👌 🔥
        heart hands = 🫶 ❤️ 💕
        pinky promise = 🤙 🤞 💯
        touch grass = 🌱 🌿 😂 ☀️
        spill the tea,give me the tea = ☕ 👀 🫖 😱
        hot take,unpopular opinion = 🔥 🌶️ 👀 🎤
        plot twist = 🤯 🍿 👀 😱
        big mood,living the dream = 😌 🫠 💀 ✨
        good vibes,positive vibes = ✨ 😌 🌈 🫶
        bad vibes,weird vibes = 😬 🚩 😒
        under the weather = 🤒 🤧 🍵 🫂
        out of office,work from home,working from home = 💻 🏠 ☕ 🌴
        late night,all nighter,night owl = 🌙 🦉 ☕ 😴
        early bird,wake up,waking up = 🌅 ⏰ ☕ 🐦
        sweet tooth = 🍰 🍪 🍦 🍫
        time to eat,let's eat,lets eat,grab food = 🍽️ 😋 🍕 🌮
        time for bed,going to bed,going to sleep,off to bed = 🛏️ 😴 🌙 💤
        check it out,take a look = 👀 ✨ 👉
        just kidding,only joking = 😜 😂 😉
        i don't know,i dont know = 🤷 🤔 😕
        never mind = 😅 🤷 👋
        let me know = 💬 📱 👍
        burnt out,burn out,dead tired,so tired = 🫩 😮‍💨 😴 🛏️
        need coffee,iced coffee,coffee break = ☕ 🧊 🫩 ✨
        bubble tea,milk tea = 🧋 ✨
        ice cream = 🍦 🍨 🍧 😋
        hot dog = 🌭 ⚾
        french fries = 🍟 🍔
        fried chicken = 🍗 🐔 😋
        peanut butter = 🥜 🥪
        apple pie = 🥧 🍎
        birthday cake = 🎂 🎉 🥳
        alarm clock = ⏰ 😴
        credit card = 💳 🛍️
        shooting star = 🌠 ✨ 💫
        full moon = 🌕 🌙 ✨
        christmas tree = 🎄 ✨ 🎁
        video game,video games = 🎮 🕹️ 🏆
        roller coaster = 🎢 😱 🙌
        polar bear = 🐻‍❄️ ❄️
        black cat = 🐈‍⬛ 🐾 🎃
        shake head,shaking head = 🙂‍↔️ 🙅
        nod head,nodding head = 🙂‍↕️ 👍
        so good,so yummy,so delicious = 😋 🤤 🔥 👌
        so cute,too cute = 🥰 🥹 💖 ✨
        so funny,too funny,i'm dead,im dead,i'm crying,im crying,dying laughing = 😂 🤣 💀 😭
        hang out,hanging out = 🛋️ ☕ 🎉 👯
        pink heart = 🩷 💕
        blue heart = 💙 🩵
        purple heart = 💜
        green heart = 💚
        yellow heart = 💛
        orange heart = 🧡
        black heart = 🖤
        white heart = 🤍
        brown heart = 🤎
        grey heart,gray heart = 🩶
        """

    /// One line per entry: comma-separated words, then 1 to 4 space-separated emoji.
    private static let wordData = """
        lol 😂 🤣 💀 😆
        lmao,lmfao 🤣 😂 💀 😭
        rofl 🤣 😂 😆
        haha,hahaha,hahahaha,hehe 😄 😂 🤣 😆
        laugh,funny,hilarious,comedy 😂 🤣 😆 💀
        joke,joking,kidding,jk 😜 😂 🤡 😉
        smile,smiling,grin 😊 😁 🙂 😄
        happy,glad,joy,joyful,cheerful,delighted 😊 😄 🥳 ✨
        excited,hyped,hype,stoked,pumped,thrilled,ecstatic,overjoyed 🤩 🎉 🔥 🙌
        sad,unhappy,upset,gloomy,bummed,bummer,disappointed 😢 😞 🥺 😔
        cry,crying,tears,sob,sobbing,bawling 😭 😢 🥹 💧
        angry,mad,furious,rage,livid,pissed 😠 😡 🤬 💢
        annoyed,ugh,irritated,frustrated 😒 🙄 😤 😮‍💨
        scared,afraid,fear,scary,terrified,creepy 😱 😨 👻 😳
        nervous,anxious,stressed,panic,panicking,overwhelmed,swamped 😬 😰 😵‍💫 🫠
        worried,worry,concerned 😟 😕 😰 🫂
        shocked,shock,omg,omfg,wow,whoa,woah 😮 😱 🤯 😳
        shook,shaken,stunned 🫨 😱 😳 🤯
        surprise,surprised,plot 😲 🎉 😮 ✨
        confused,huh,wtf,wth,puzzled 😕 🤔 😵‍💫 🤨
        think,thinking,hmm,hmmm,wonder,curious 🤔 💭 🧠 👀
        idea,smart,genius,clever,brilliant 💡 🧠 ✨ 👏
        brain,mind 🧠 💭 💡
        love,loves,loving,luv,ily ❤️ 🥰 😍 💕
        heart,hearts ❤️ 🩷 💕 💖
        crush,adore,infatuated,obsessed 😍 💘 🥰 🔥
        kiss,kisses,xoxo,mwah,smooch 😘 💋 🥰 ❤️
        hug,hugs,cuddle,snuggle,embrace 🤗 🫂 ❤️ 🫶
        miss,missing,longing 🥺 💔 💕 🫂
        heartbroken,breakup,heartbreak 💔 😭 ❤️‍🩹 🫂
        cute,adorable,precious 🥰 🥹 💖 ✨
        beautiful,pretty,gorgeous,stunning,lovely 😍 ✨ 🌸 💖
        amazing,incredible,fantastic,wonderful,phenomenal,awesome,epic 🤩 ✨ 🔥 👏
        hot,sexy,steamy 🔥 🥵 🌶️ 😘
        cool,rad,dope 😎 🆒 🔥 👌
        chill,chilling,relax,relaxed,relaxing,cozy,comfy,snuggly 😌 🛋️ ☕ 🧸
        nice,great,good,solid,neat 👍 😊 ✨ 👌
        ok,okay,k,kk,alright,aight 👌 👍 😊
        yes,yeah,yep,yup,sure,yess,ya,yea 👍 ✅ 🙂‍↕️ 🙌
        agree,agreed,nod,nodding,facts 🙂‍↕️ 👍 💯 🙌
        no,nope,nah,naw,disagree 👎 ❌ 🙂‍↔️ 🙅
        maybe,idk,dunno,unsure 🤷 🤔 😕
        thanks,thank,thx,ty,tysm,grateful,thankful,appreciate,appreciated 🙏 😊 🫶 ❤️
        please,pls,plz,begging 🙏 🥺 ✨
        sorry,oops,whoops,apologize,apologies 😅 🙏 😬 😔
        pray,praying,blessed,amen,hope,hoping 🙏 ✨ 🤞 💛
        clap,bravo,applause,encore,impressed,impressive 👏 🙌 🎉 🔥
        congrats,congratulations,yay,woohoo,wahoo,hooray 🎉 👏 🥳 🥂
        party,celebrate,celebration,fiesta 🎉 🥳 🪩 🍾
        birthday,bday,hbd 🎂 🎉 🥳 🎈
        anniversary,milestone 🥂 ❤️ 🎉 ✨
        cake,cupcake 🎂 🍰 🧁
        gift,present,presents 🎁 🎀 🎉
        balloon,balloons 🎈 🎉 🥳
        wedding,married,marry,engaged,engagement,bride,groom 💍 💒 🥂 ❤️
        ring,proposal 💍 💎 ✨
        baby,babies,newborn,pregnant 👶 🍼 🤰 💕
        babe,bae,hun,sweetheart,darling,sweetie ❤️ 🥰 😘 💕
        wife,wifey,husband,hubby,partner,spouse ❤️ 💍 🥰 💑
        bf,boyfriend,gf,girlfriend ❤️ 🥰 😘 💑
        family 👨‍👩‍👧 🏠 ❤️ 🫶
        friend,friends,bestie,bff,buddy,pal,homie 👯 🫶 🤝 💖
        fam,squad,crew,gang,team 🙌 👯 🔥 🫶
        mom,mother,mama,mommy 👩 ❤️ 💐 🫶
        dad,father,papa,daddy 👨 ❤️ 🏆
        sister,sis,brother,sibling,twin 👯 ❤️ 🫶
        grandma,nana,grandpa,gramps 👵 👴 ❤️
        kid,kids,child,children,toddler 🧒 👶 ❤️
        fire,lit,flame,blazing 🔥 💥 ✨
        hundred,100,perfect,exactly,perfection 💯 ✨ 👌 🔥
        muscle,strong,gym,workout,flex,lifting,gains 💪 🏋️ 🔥 💦
        run,running,jog,jogging,sprint,marathon 🏃 💨 👟 💪
        walk,walking,stroll 🚶 👟 🌳
        dance,dancing,boogie,disco 💃 🕺 🪩 🎶
        swim,swimming,pool 🏊 🌊 🛟 ☀️
        bike,cycling,bicycle 🚲 🚴 💨
        yoga,pilates,meditate,meditating,zen,stretch,stretching 🧘 🪷 😌 💪
        eyes,look,see,watching,stare,peek,peeking 👀 🫣 👁️
        ear,listen,hear,listening 👂 🎧 🎵
        nose,smell,sniff 👃 🌸
        tongue,lick 👅 😛
        point,pointing 👉 👇 👆
        wave,hi,hello,hey,heyy,hiya,howdy,bye,goodbye,cya,later 👋 😊 ✨
        omw,otw,coming,heading 🏃 🚗 💨 📍
        brb,afk,sec ⏳ 👋 🏃
        lmk,btw 💬 📱 👉
        fyi,psa,announce,announcement 📢 ℹ️ 👀
        salute,respect,aye,roger 🫡 ✊ 💯
        melt,melting,overheated,embarrassed 🫠 😳 🥵 😅
        shy,bashful,blushing,flustered 😊 😳 🫣 🙈
        bored,boring,blah 🥱 😐 🫠
        lonely,alone 🥺 💔 🫂
        jealous,envious,jelly 👀 😒 😤
        speechless,flabbergasted 😶 🤯 😱 🤐
        ghost,ghosted,boo,haunted 👻 🎃 💀
        skull,dead,dying,ded 💀 ☠️ 😂 😭
        poop,crap,shit 💩 🚽
        clown,clowning,circus 🤡 🎪 💀
        alien,ufo,extraterrestrial 👽 🛸 🌌
        robot,ai,bot,android 🤖 🧠 💻 ⚡
        devil,evil,naughty,mischief 😈 👿 🔥 😏
        angel,innocent,halo,saint 😇 ✨ 🤍
        sleep,sleeping,asleep,sleepy,snooze,drowsy 😴 💤 🌙 🛏️
        tired,exhausted,burnout,drained,groggy 🫩 😩 😴 😮‍💨
        bed,nap,napping,pillow,overslept 🛏️ 😴 💤 🌙
        sick,ill,flu,fever,cough,sniffles,allergies 🤒 🤧 🤢 🍵
        headache,migraine,dizzy 🤕 😵‍💫 💊
        hurt,pain,ouch,ow,bruised,injured 🤕 🩹 ❤️‍🩹
        doctor,nurse,clinic,checkup 🩺 🏥 👩‍⚕️
        dentist,tooth,teeth,braces 🦷 😁 ✨
        therapy,therapist,mental 🧠 🛋️ 🫶 ✨
        hospital,emergency,er 🏥 🚑 🚨
        medicine,meds,pill,pills,vitamins 💊 🩺 💧
        vomit,puke,gross,ew,eww,yuck,disgusting 🤮 🤢 😬
        cold,freezing,chilly,shivering 🥶 ❄️ 🧣 ⛄
        sweat,sweaty,humid 😅 💦 🥵
        star,stars,starry ⭐ 🌟 ✨ 💫
        sparkle,sparkles,magic,magical,glitter,shiny,manifest,manifesting ✨ 🪄 🌟 💫
        moon,night,midnight,lunar 🌙 🌕 🌃 ✨
        sun,sunny,sunshine,daylight ☀️ 🌞 🕶️ ✨
        rain,rainy,raining,drizzle,downpour 🌧️ ☔ 💧 ☁️
        snow,snowing,snowy,blizzard,frost ❄️ ☃️ 🌨️ 🥶
        storm,thunder,thunderstorm ⛈️ ⚡ 🌩️ 🌧️
        lightning,electric,bolt ⚡ 🌩️ 💥
        wind,windy,breeze,gust 💨 🌬️ 🍃
        cloud,cloudy,overcast ☁️ ⛅ 🌥️
        rainbow,rainbows 🌈 ✨ ☀️
        weather,forecast 🌤️ 🌦️ 🌡️
        hurricane,tornado,cyclone 🌪️ 🌀 ⚠️
        fireworks,sparkler 🎆 🎇 ✨ 🎉
        tree,trees,forest,woods 🌳 🌲 🍃 🏕️
        plant,plants,garden,gardening,potted,patio 🪴 🌱 🌿 ☀️
        flower,flowers,bloom,bouquet 🌸 💐 🌺 🌷
        rose,roses 🌹 💐 ❤️
        sunflower 🌻 ☀️ 💛
        tulip 🌷 🌸 💐
        cactus,desert 🌵 🏜️ ☀️
        mushroom,mushrooms,shroom 🍄 🍄‍🟫 🌿
        leaf,leaves,foliage 🍃 🍂 🌿
        fall,autumn 🍂 🍁 🎃 🧣
        spring,blossom 🌷 🌸 🐝 ☀️
        summer,heatwave ☀️ 🏖️ 🕶️ 🍉
        winter,icy ❄️ ⛄ 🧣 🥶
        earth,world,planet,globe 🌍 🌎 🌏 ✨
        space,galaxy,cosmos,universe,nebula 🌌 🪐 🚀 ✨
        rocket,rocketship,launch,blastoff 🚀 🛸 🔥
        beach,sand,shore,coast 🏖️ 🌊 ☀️ 🐚
        ocean,sea,waves,surf,surfing 🌊 🏄 🐚 🏖️
        mountain,mountains,hike,hiking,trail,summit ⛰️ 🏔️ 🥾 🌲
        camp,camping,tent,bonfire,campfire ⛺ 🏕️ 🔥 🌲
        island,tropical,paradise 🏝️ 🌴 🥥 🌊
        picnic,park 🧺 🌳 ☀️ 🍓
        dog,dogs,puppy,pup,doggo,pupper,hound 🐶 🐕 🐾 ❤️
        cat,cats,kitty,kitten,meow,purr 🐱 🐈 🐾 ❤️
        vet,pet,pets 🐾 🐶 🐱 ❤️
        bird,birds,chirp 🐦 🕊️ 🪶
        phoenix,reborn 🐦‍🔥 🔥 ✨
        eagle,hawk 🦅 🇺🇸
        owl,owls 🦉 🌙
        duck,duckling 🦆 🐣
        goose,swan 🪿 🦢
        parrot,flamingo,peacock 🦜 🦩 🦚
        penguin 🐧 ❄️
        horse,pony,unicorn 🐴 🐎 🦄 ✨
        cow,moo 🐄 🐮 🥛
        pig,piggy,oink 🐷 🐖
        chicken,rooster,hen 🐔 🍗 🐣
        bear,teddy 🐻 🧸 🐻‍❄️
        bunny,rabbit,hop 🐰 🐇 🥕
        mouse,rat,hamster 🐭 🐹 🧀
        monkey,ape,gorilla 🐒 🐵 🙈
        lion,roar 🦁 👑
        tiger 🐯 🐅
        fox,foxy 🦊 ✨
        wolf,howl 🐺 🌕
        panda 🐼 🎋
        koala,sloth,otter 🐨 🦥 🦦
        raccoon,hedgehog,squirrel,deer 🦝 🦔 🐿️ 🦌
        giraffe,elephant,zebra,hippo,rhino 🦒 🐘 🦓 🦛
        dragon,wyvern 🐉 🐲 🔥
        snake,serpent 🐍 🌿
        turtle,tortoise 🐢 🌿
        frog,toad 🐸 🪷 🌿
        bee,honey,bumblebee 🐝 🍯 💛
        butterfly,moth,ladybug,snail 🦋 🐞 🐌 ✨
        spider,web,bug,bugs 🕷️ 🕸️ 🐛
        shark,jaws 🦈 🌊
        whale,dolphin,seal 🐳 🐬 🦭 🌊
        octopus,squid,jellyfish,coral 🐙 🪼 🪸 🌊
        crab,lobster,shrimp 🦀 🦞 🦐
        fish,fishing,aquarium 🐟 🐠 🎣 🌊
        dinosaur,dino,trex 🦖 🦕
        bat,vampire 🦇 🧛 🎃
        food,hungry,starving,eat,eating,feast 🍽️ 😋 🍴 🤤
        yum,yummy,delicious,tasty,scrumptious,mouthwatering 😋 🤤 👌 🔥
        snack,snacks,munchies 🍿 🥨 🍪 😋
        brunch,breakfast 🍳 🥞 🥐 🥂
        lunch 🥪 🥗 🌯 🍽️
        dinner,supper 🍽️ 🍝 🥩 🍷
        dessert,sweets,treat 🍰 🍨 🍩 🍪
        takeout,doordash,ubereats,grubhub,leftovers 🥡 🛵 🍕 🍔
        bakery,cafe,bistro 🥐 ☕ 🧁 🍰
        pizza,slice 🍕 😋 🔥
        burger,hamburger,cheeseburger 🍔 🍟 😋
        fries,chips 🍟 🧂
        hotdog,corn 🌭 🌽
        taco,tacos,quesadilla 🌮 🌶️ 🥑 😋
        burrito,wrap 🌯 🌮
        nachos,guac,guacamole,avocado,salsa 🥑 🌮 🌶️ 🍋‍🟩
        sushi,sashimi,bento,poke 🍣 🍱 🥢 😋
        ramen,noodles,pho,udon 🍜 🥢 😋
        dumpling,dumplings,gyoza,dimsum 🥟 🥢 😋
        curry,rice 🍛 🍚 😋
        spaghetti,pasta,macaroni 🍝 🧀 🍷
        bread,toast,baguette 🍞 🥖 🧈
        croissant,bagel,pretzel,waffle,waffles,pancake,pancakes 🥐 🥯 🧇 🥞
        sandwich,sub,panini 🥪 🥗
        salad,veggies,healthy 🥗 🥦 🥑 ✨
        soup,stew,chili,broth 🍲 🥣 🥄
        steak,meat,beef,ribs 🥩 🍖 🔥
        bacon,ham 🥓 🍳
        wings,drumstick 🍗 🔥 😋
        egg,eggs,omelette 🥚 🍳
        bbq,barbecue,grill,grilling 🍖 🔥 🌭 🍔
        cheese,cheesy,fondue 🧀 🫕 😋
        popcorn 🍿 🎬 👀
        cookie,cookies,biscuit,brownie 🍪 🍫 😋
        donut,doughnut 🍩 ☕ 😋
        candy,lollipop,gummy 🍬 🍭 🍫
        chocolate,cocoa 🍫 🍪 ☕
        icecream,gelato,sundae,popsicle 🍦 🍨 🍧 😋
        pie,muffin,pastry 🥧 🧁 🥐
        apple,apples 🍎 🍏
        banana,bananas 🍌
        tangerine,citrus 🍊 🍋
        lemon,lemonade 🍋 🥤 ☀️
        lime,margarita 🍋‍🟩 🍸 🍹
        strawberry,berry,berries,blueberry 🍓 🫐 😋
        grapes,vineyard 🍇 🍷
        watermelon,melon 🍉 🍈 ☀️
        peach,peaches 🍑 😋
        cherry,cherries 🍒 ✨
        pineapple,mango,coconut,kiwi 🍍 🥭 🥥 🥝
        pepper,spicy,jalapeno 🌶️ 🔥 🥵
        coffee,latte,espresso,cappuccino,caffeine ☕ 🧋 🧊 ✨
        tea,matcha,chai,teapot 🍵 🫖 🧋 ✨
        boba,bubbletea 🧋 ✨ 😋
        milk,milkshake 🥛 🥤 🍦
        water,hydrate,hydration,thirsty 💧 🚰 🥤 🧊
        juice,smoothie,soda,seltzer 🧃 🥤 🧋 🍓
        beer,beers,brewery,ipa,pint 🍺 🍻 🥨
        wine,merlot,vino,sangria 🍷 🍇 🥂
        cocktail,drink,drinks,bar,martini,whiskey,tequila,mimosa,mojito,spritz 🍸 🍹 🥃 🥂
        cheers,salut,prost 🥂 🍻 🍾 🎉
        champagne,bubbly,prosecco 🍾 🥂 🎉 ✨
        home,house,apartment,rent,moving 🏠 🏡 🔑 📦
        work,job,office,career,shift,hustle,coworker,boss 💼 💻 ☕ 📅
        promotion,raise,hired,interview 🎉 💼 🏆 🤝
        meeting,zoom,standup,presentation 📅 💻 📞 💼
        deadline,asap ⏰ ❗ 🔥 💻
        school,class,college,university,campus,grad,graduation 🏫 🎓 📚 ✨
        study,studying,homework,exam,test,quiz 📚 ✏️ 📝 🧠
        book,books,read,reading,novel,library 📖 📚 🔖 ☕
        write,writing,note,notes,journal,diary ✍️ 📝 📓 ✨
        pen,pencil ✏️ 🖊️ 📝
        teacher,professor 👩‍🏫 🍎 📚
        science,lab,chemistry,biology,experiment 🔬 🧪 🧬 ⚗️
        math,calculate,numbers 🔢 🧮 📐
        computer,laptop,mac,pc,desktop 💻 🖥️ ⌨️
        keyboard,type,typing ⌨️ 💻 ✨
        code,coding,programming,dev,developer,debug,bugfix 💻 👩‍💻 🛠️ 🚀
        wifi,internet,signal,link,website 📶 🌐 🔗 💻
        phone,call,calling,iphone,cell 📱 📞 ☎️ 💬
        text,texting,message,dm,chat,chatting 💬 📱 ✉️
        email,mail,inbox,newsletter ✉️ 📧 📬
        package,delivery,amazon,shipped,shipping,parcel 📦 🚚 📬 🎉
        groceries,grocery,supermarket,errands,costco 🛒 🛍️ 🥕 🧾
        laundry,cleaning,chores,dishes,tidy 🧺 🧹 🫧 ✨
        shower,shampoo,soap 🚿 🫧 🧼
        cooking,cook,chef,recipe,kitchen 🍳 👨‍🍳 🔪 😋
        baking,bake,baker 🧁 🥐 🍪 🍰
        camera,photo,picture,pic,selfie,snapshot,screenshot 📷 📸 🖼️ ✨
        video,movie,film,cinema,netflix,streaming 🎬 🎥 🍿 📺
        tv,television,show,binge 📺 🛋️ 🍿
        podcast,podcasts,radio,mic,microphone 🎙️ 🎧 📻
        music,song,songs,playlist,tunes,jamming 🎵 🎶 🎧 🪩
        concert,festival,gig,live 🎤 🎸 🎟️ 🎉
        sing,singing,karaoke 🎤 🎶 ✨
        guitar,rock 🎸 🤘 🎶
        piano,keys 🎹 🎵
        drum,drums,beat 🥁 🎵 🎶
        headphones,airpods,earbuds 🎧 🎵 🎶
        game,games,gaming,gamer,xbox,playstation,switch 🎮 🕹️ 🏆 🔥
        chess,boardgame,dice,cards ♟️ 🎲 🃏
        win,won,winner,winning,victory,champion,champ 🏆 🥇 🎉 🔥
        medal,first,second,third 🥇 🥈 🥉 🏆
        lose,lost,defeat 😞 💔 😅
        soccer,futbol ⚽ 🥅 🏆
        football,nfl,touchdown 🏈 🏟️ 🎉
        basketball,nba,hoops 🏀 🏆
        baseball,mlb ⚾ 🏟️ 🌭
        tennis,pickleball 🎾 🏓
        golf ⛳ 🏌️
        bowling,skating,ski,skiing,snowboard,climbing 🎳 ⛸️ 🎿 🏂
        art,paint,painting,draw,drawing,sketch,craft 🎨 🖌️ ✏️ ✨
        knit,knitting,sew,sewing,yarn 🧶 🪡
        shopping,shop,mall,sale,deal,bargain 🛍️ 🛒 🏷️ 💸
        money,cash,paid,pay,payday,salary,bonus,bills,budget 💰 💵 💸 🤑
        rich,wealthy,millionaire,stonks 🤑 💰 📈 💎
        bank,savings,invest 🏦 💰 💳 📈
        card,credit,debit,receipt 💳 🧾 💰
        car,drive,driving,traffic,commute,uber,lyft,parking 🚗 🚙 🚦 🛣️
        gas,fuel,ev ⛽ 🔋 🚗
        bus,subway,metro 🚌 🚇
        train,rail 🚆 🚄
        plane,flight,fly,flying,airport,jet,passport,layover,boarding ✈️ 🛫 🧳 🛂
        travel,trip,vacation,vacay,getaway,hotel,airbnb,resort,staycation 🧳 ✈️ 🏖️ 🏨
        disney,themepark 🏰 🎢 ✨ 🎆
        map,directions,gps,navigate 🗺️ 🧭 📍
        boat,ship,cruise,yacht,sail,sailing 🚢 ⛵ 🛥️ 🌊
        police,cop,cops,siren 🚓 👮 🚨
        firefighter,firetruck 🚒 🧑‍🚒
        ambulance 🚑 🚨
        city,downtown,skyline 🏙️ 🌆 🌃 ✨
        time,clock,schedule,calendar,alarm ⏰ 🕒 📅
        late,hurry,rush,tardy ⏰ 🏃 💨 😅
        wait,waiting,patience,loading ⏳ ⌛ 👀
        soon,upcoming 🔜 ⏳ ✨
        new,fresh,brandnew 🆕 ✨ 🔥
        free,gratis 🆓 🎉 🙌
        top,peak 🔝 🏆 🔥
        up,higher,rising ⬆️ 📈 🚀
        down,lower,drop ⬇️ 📉
        check,done,finished,complete,completed,approved ✅ ✔️ 🎉 🙌
        wrong,fail,failed,error ❌ 🚫 😬
        warning,careful,caution,alert,danger ⚠️ 🚨 ❗
        stop,halt,pause 🛑 ✋
        question,why,what,how ❓ 🤔
        important,urgent,priority ❗ ⚠️ 📌
        secret,shh,shhh,quiet,whisper,hush 🤫 🤐 🔇
        lock,locked,private,security,password 🔒 🔐 🛡️
        key,unlock 🔑 🗝️ ✨
        bomb,boom,explode,explosion 💣 💥 🔥
        gun,watergun 🔫
        knife,blade 🔪
        tool,tools,fix,repair,diy,build,building 🔧 🛠️ 🔨
        light,lamp,bulb,bright 💡 🔦 ✨
        candle,candles 🕯️ ✨ 😌
        battery,charge,charging,lowbattery 🔋 🪫 ⚡
        trash,garbage,rubbish,dumpster 🗑️ 🚮
        haircut,hair,salon,barber 💇 💈 ✂️ ✨
        nails,manicure,pedicure 💅 ✨ 💖
        makeup,lipstick,skincare,beauty 💄 🧴 🪞 ✨
        spa,massage,sauna,bath,bubblebath 💆 🛁 🫧 🕯️
        outfit,ootd,dress,fashion,style,clothes,hoodie 👗 👔 🕶️ ✨
        shoes,sneakers,heels,boots 👟 👠 🥾 ✨
        glasses,shades,sunglasses 😎 👓 🕶️
        umbrella,raincoat ☔ ☂️ 🌧️
        backpack,purse,bag,luggage,suitcase 🎒 👜 🧳
        christmas,xmas,yuletide 🎄 🎅 🎁 ✨
        santa,elf 🎅 🤶 🎄
        halloween,spooky,october 🎃 👻 🦇 🍬
        pumpkin,spice 🎃 🍂 ☕
        thanksgiving,turkey 🦃 🍂 🥧 🧡
        easter 🐣 🐰 🥚 🌸
        valentine,valentines,romance,romantic 💘 🌹 ❤️ 🥰
        newyear,nye 🎆 🥳 🥂 ✨
        holiday,holidays,festive 🎄 🎉 ✨ 🎁
        reunion,hangout,catchup 🤗 🥂 🎉 💬
        weekend,saturday,sunday 🎉 🛋️ ☀️ 😎
        monday,mondays 😩 ☕ 🫩 💀
        tuesday,wednesday,thursday 📅 ☕ 💻
        friday,tgif 🎉 🍻 🥳 🙌
        morning,sunrise,dawn 🌅 ☀️ ☕ 😊
        afternoon 🌤️ ☕ 😊
        evening,sunset,dusk 🌇 🌆 ✨ 🌙
        goodnight,gn,nighty 🌙 😴 ✨ 🛏️
        crown,king,queen,royal,royalty 👑 ✨ 💎 💅
        diamond,gem,crystal,bling 💎 💍 ✨
        brag,boast,proud 💪 😎 🥹 👏
        nerd,geek,nerdy,geeky 🤓 💻 📚
        sus,suspicious,sketchy,shady 🤨 👀 🕵️ 🚩
        cap,lie,lying,liar 🧢 🤥 👀
        nocap,fr,frfr,legit,valid,truth 💯 🙌 ✅ 🔥
        slay,slaying,iconic,fierce,ate,legend,legendary,elite 💅 ✨ 👑 🔥
        vibe,vibes,vibing,aesthetic ✨ 😌 🪩 🌸
        mood,relatable 😌 🫠 💀 ✨
        bruh,smh,sigh 🤦 😮‍💨 💀
        facepalm 🤦 😮‍💨
        shrug,whatever,meh 🤷 😒 😐
        eyeroll,seriously 🙄 😒 😑
        wink,flirt,flirting 😉 😘 😏 ✨
        tease,teasing,cheeky 😜 😏 😉
        silly,goofy,dorky,derpy 🤪 😜 🙃 😂
        crazy,insane,wild,unhinged,chaotic,chaos,feral 🤪 🤯 🔥 💀
        mindblown 🤯 💥 😱
        cringe,yikes,oof,yikess 😬 🫣 💀
        awkward,awk,uncomfortable 😬 😅 🫠
        relieved,phew,finally 😮‍💨 😌 🙌 ✨
        calm,peace,peaceful,serene 😌 ☮️ ✌️ ✨
        sweet,aww,awww,wholesome 🥰 🥹 🫶 💖
        sheesh,bet,rizz,based,goat 🔥 😮‍💨 🐐 💯
        savage,brutal,ruthless 💀 🔥 😈
        drama,dramatic,gossip,juicy ☕ 👀 🍿 😱
        messy,disaster,trainwreck 🔥 💀 🤪 🌪️
        best,favorite,favourite,fave,fav ⭐ ❤️ 🏆 ✨
        worst,terrible,awful,horrible 😩 👎 💀 😬
        weird,strange,bizarre,odd 🤨 🙃 👀
        classic,vintage,retro,nostalgia,nostalgic 📼 🕰️ ✨ 🥹
        promise,swear 🤞 🤙 💯
        cooked,doomed,rip 💀 🔥 😭
        lowkey,highkey 👀 🤫 💯
        delulu 🤡 ✨ 🫠
        pride,lgbt,lgbtq 🏳️‍🌈 🌈 ❤️ ✨
        trans,transgender 🏳️‍⚧️ 🩵 🩷 🤍
        hundredpercent 💯
        target,goal,goals,focus 🎯 🏆 💪
        red ❤️ 🔴 🌹
        pink 🩷 🌸 🎀
        orange 🍊 🧡 🟠
        yellow 💛 🟡 🌻
        green 💚 🟢 🌿
        blue 💙 🩵 🔵
        purple,violet 💜 🟣 🍇
        black 🖤 ⚫
        white 🤍 ⚪
        brown 🤎 🟤
        grey,gray 🩶
        gold,silver 🥇 🥈 ✨
        """
}
