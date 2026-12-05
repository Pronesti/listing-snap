import Foundation

/// Per-site field extraction. Every script is `common` + one site block and
/// returns a JSON string shaped as:
///
///   page      generic metadata (title, canonical, Open Graph)
///   listing   the fields that define the listing; these are hashed to detect changes
///   volatile  values that change without the listing changing (view counts, "published N days ago")
///   jsonLd    the page's structured data, kept for reference
///
/// Selectors live here so a markup change on one site is a one-place fix.
/// They were written against pages captured on 2026-12-04.
enum Extractors {
    /// Parses the JSON object or array starting at `source[start]` by matching
    /// brackets, so it can be read out of a larger script.
    static let jsonAt = #"""
        const jsonAt = (source, start) => {
            let depth = 0, inString = false, escaped = false;
            for (let i = start; i < source.length; i++) {
                const char = source[i];
                if (inString) {
                    if (escaped) escaped = false;
                    else if (char === '\\') escaped = true;
                    else if (char === '"') inString = false;
                    continue;
                }
                if (char === '"') inString = true;
                else if (char === '[' || char === '{') depth++;
                else if (char === ']' || char === '}') {
                    depth--;
                    if (depth === 0) {
                        try { return JSON.parse(source.slice(start, i + 1)); } catch { return null; }
                    }
                }
            }
            return null;
        };

        """#

    /// MercadoLibre's ordinary listings show 5 photos and load the rest into a
    /// gallery when one is clicked. This requests that gallery, as the click
    /// would, and returns its photo URLs, or null. Developments show every
    /// photo on the page and have no such gallery.
    static let mercadolibreGallery = jsonAt + #"""
        const source = [...document.scripts].map(script => script.textContent).join('\n');
        const link = source.match(/vis-modals(?:\/|\\u002F)gallery(?:\/|\\u002F)(MLA\d+)/);
        if (!link) return null;
        try {
            const response = await fetch(`/vis-modals/gallery/${link[1]}`, {
                credentials: 'include',
                signal: AbortSignal.timeout(20000),
            });
            if (!response.ok) return null;
            const html = await response.text();
            const tabs = html.match(/"tabs"\s*:\s*(?=\[)/);
            if (!tabs) return null;
            const pictures = (jsonAt(html, tabs.index + tabs[0].length) || []).find(tab => tab.id === 'pictures');
            const urls = pictures
                ? pictures.multimedia.flatMap(group => group.elements || []).map(item => item.src_high || item.src)
                : [];
            return urls.length ? [...new Set(urls.filter(Boolean))] : null;
        } catch {
            return null;
        }
        """#

    /// Helpers shared by all sites.
    static let common = jsonAt + #"""
        const clean = value => (value || '').replace(/\s+/g, ' ').trim();
        const text = (selector, root = document) => {
            const node = root.querySelector(selector);
            return node ? clean(node.innerText) || null : null;
        };
        const texts = (selector, root = document) =>
            [...root.querySelectorAll(selector)].map(node => clean(node.innerText)).filter(Boolean);
        const attr = (selector, name) => {
            const node = document.querySelector(selector);
            return node ? node.getAttribute(name) : null;
        };
        const jsonLd = [...document.querySelectorAll('script[type="application/ld+json"]')]
            .map(node => { try { return JSON.parse(node.textContent); } catch { return null; } })
            .filter(Boolean);
        const ldOfType = (...types) => jsonLd.find(item => types.includes(item['@type'])) || null;
        const page = {
            title: document.title,
            h1: text('h1'),
            canonical: attr('link[rel="canonical"]', 'href'),
            ogTitle: attr('meta[property="og:title"]', 'content'),
            ogImage: attr('meta[property="og:image"]', 'content'),
        };

        """#

    static let zonaprop = #"""
        // "venta USD 135.000": the operation is the outer span, the amount the inner one.
        const prices = [...document.querySelectorAll('.price-container-property .price-item-container')]
            .map(item => {
                const outer = item.querySelector('.price-value > span');
                const inner = outer ? outer.querySelector('span') : null;
                const amount = inner ? clean(inner.textContent) : null;
                const operation = outer && inner
                    ? clean(outer.textContent.replace(inner.textContent, ''))
                    : null;
                return { operation, amount };
            })
            .filter(price => price.amount);

        // The page embeds its own data object (`avisoInfo`) in an inline script.
        // It is present from first load, unlike some sections that render late.
        const infoScript = [...document.scripts]
            .map(script => script.textContent)
            .find(source => source.includes('const avisoInfo')) || '';
        const quotedValue = key => {
            const match = infoScript.match(new RegExp(`'${key}'\\s*:\\s*'([^']*)'`));
            return match ? match[1] : null;
        };
        // Reads the JSON object or array that follows `'key':`.
        const jsonValue = key => {
            const match = infoScript.match(new RegExp(`'${key}'\\s*:\\s*(?=[\\[{])`));
            return match ? jsonAt(infoScript, match.index + match[0].length) : null;
        };

        const priceData = (jsonValue('pricesData') || []).flatMap(entry =>
            (entry.prices || []).map(price => ({
                operation: entry.operationType ? entry.operationType.name : null,
                currency: price.currency || price.isoCode || null,
                amount: price.amount ?? null,
            }))
        );

        const generalFeatures = {};
        for (const [group, items] of Object.entries(jsonValue('generalFeatures') || {})) {
            generalFeatures[group] = Object.values(items)
                .map(item => item.value ? `${item.label}: ${item.value}` : item.label)
                .sort();
        }

        const priceBlock = text('.price-container-property') || '';
        const expensesMatch = priceBlock.match(/expensas[^\d$]*\$?\s*[\d.]+/i);

        // Photo URLs only exist inside an inline script, not as <img> tags.
        const photos = [...new Set(
            [...document.scripts].flatMap(script =>
                [...script.textContent.matchAll(/"resizeUrl1200x1200":"([^"]+)"/g)].map(match => match[1])
            )
        )];

        const ld = ldOfType('House', 'Apartment', 'SingleFamilyResidence', 'Residence', 'Place', 'Product');

        const listing = {
            title: text('h1'),
            summary: text('.title-type-sup-property'),
            status: quotedValue('status'),
            reserved: quotedValue('reserved'),
            prices,
            priceData,
            expenses: expensesMatch ? clean(expensesMatch[0]) : null,
            address: text('.section-location-property h4'),
            features: texts('#section-icon-features-property li.icon-feature'),
            generalFeatures,
            description: text('#longDescription'),
            publisher: text('[data-qa="linkMicrositioAnunciante"]'),
            codes: texts('#reactPublisherCodes li'),
            photoCount: photos.length,
            photos,
            structured: ld ? {
                type: ld['@type'],
                floorSize: ld.floorSize ? ld.floorSize.value : null,
                rooms: ld.numberOfRooms ?? null,
                bedrooms: ld.numberOfBedrooms ?? null,
                bathrooms: ld.numberOfBathroomsTotal ?? null,
            } : null,
        };
        const volatile = { viewsAndAge: texts('#user-views p') };
        return JSON.stringify({ page, listing, volatile, jsonLd });
        """#

    static let mercadolibre = #"""
        const product = ldOfType('Product');
        const offer = product && product.offers ? product.offers : null;

        // Developments and ordinary listings use different wrappers, but both
        // render their attributes as rows of the same table component.
        const specs = {};
        for (const row of document.querySelectorAll('tr.andes-table__row')) {
            // textContent, not innerText: the full table sits in a collapsed section.
            const header = row.querySelector('th');
            const cell = row.querySelector('td');
            const key = header ? clean(header.textContent) : '';
            if (key) specs[key] = cell ? clean(cell.textContent) : null;
        }

        // Developments show a carousel; ordinary listings show a five-photo mosaic
        // whose alt text ("Imagen 1 de 21 de ...") carries the real total.
        const galleryImages = [...document.querySelectorAll(
            'img.ui-pdp-gallery__figure__image, img.gallery-image__image'
        )];
        const photos = [...new Set(
            galleryImages
                .map(img => img.getAttribute('data-zoom') || img.getAttribute('src'))
                .filter(Boolean)
        )];
        const totalMatch = galleryImages
            .map(img => (img.getAttribute('alt') || '').match(/^Imagen \d+ de (\d+) /))
            .find(Boolean);

        // "Casa en Venta | Publicado hace 6 meses": only the first part is stable.
        const subtitleParts = (text('.ui-pdp-subtitle') || '').split('|').map(clean).filter(Boolean);
        const isAge = part => /^publicado /i.test(part);

        const statusMatch = (document.body.innerText.match(/Publicación (pausada|finalizada)/i) || [])[0];

        const listing = {
            id: product ? product.productID : null,
            title: text('h1.ui-pdp-title'),
            subtitle: subtitleParts.filter(part => !isAge(part)).join(' | ') || null,
            highlights: texts('.ui-pdp-highlighted-specs-res__icon-label'),
            priceLabel: text('.ui-pdp-price__upper'),
            price: offer ? offer.price : null,
            currency: offer ? offer.priceCurrency : null,
            availability: offer && offer.availability ? offer.availability.split('/').pop() : null,
            statusNotice: statusMatch || null,
            address: text('.ui-vip-location__subtitle .ui-pdp-media__title'),
            specs,
            description: text('.ui-pdp-description__content'),
            photoCount: totalMatch ? Number(totalMatch[1]) : photos.length,
            photos,
            // Passed in by the app; see `mercadolibreGallery`.
            ...(Array.isArray(gallery) && gallery.length ? { gallery } : {}),
        };
        const volatile = {
            published: subtitleParts.find(isAge) || null,
            priceValidUntil: offer ? offer.priceValidUntil : null,
        };
        return JSON.stringify({ page, listing, volatile, jsonLd });
        """#
}
