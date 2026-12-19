"""Telugu for every English line of the fraud cards (phone test 2026-12-19: the gold hallmark card showed
English "how to check" and "where to complain" lines on a Telugu screen). Keyed by the English line, so a
changed English line without its Telugu fails ``tests/test_phone_test_1219b.py``."""

TE = {
    'Cyber fraud helpline 1930 (call immediately after money is lost)':
        'సైబర్ మోసం హెల్ప్\u200cలైన్ 1930 (డబ్బు పోయిన వెంటనే కాల్ చేయండి)',
    'National Cybercrime Reporting Portal':
        'జాతీయ సైబర్ క్రైమ్ ఫిర్యాదు పోర్టల్',
    'National Consumer Helpline 1915 (WhatsApp / SMS 8800001915)':
        'జాతీయ వినియోగదారుల హెల్ప్\u200cలైన్ 1915 (WhatsApp / SMS 8800001915)',
    'e-Jagriti (file a consumer commission case online)':
        'ఇ-జాగృతి (వినియోగదారుల కమిషన్\u200cలో ఆన్\u200cలైన్\u200cలో కేసు వేయండి)',
    'Sanchar Saathi — Chakshu (report suspected fraud calls / SMS / WhatsApp)':
        'సంచార్ సాథీ — చక్షు (మోసం అనిపించే కాల్ / SMS / WhatsApp ఫిర్యాదు)',
    'BIS Care app (verify ISI / BIS marks and gold HUID hallmark)':
        'BIS Care యాప్ (ISI / BIS ముద్ర, బంగారం HUID హాల్\u200cమార్క్ చెక్ చేయండి)',
    'VAHAN citizen services (registration, owner count, hypothecation)':
        'వాహన్ సేవలు (రిజిస్ట్రేషన్, ఎంతమంది యజమానులు, లోన్ ఉందా)',
    'e-Challan (pending traffic fines on a vehicle)':
        'ఇ-చలాన్ (వాహనంపై కట్టాల్సిన ట్రాఫిక్ జరిమానాలు)',
    'AP RERA (check project registration)':
        'AP RERA (ప్రాజెక్ట్ రిజిస్ట్రేషన్ చెక్ చేయండి)',
    'Telangana RERA (check project registration)':
        'తెలంగాణ RERA (ప్రాజెక్ట్ రిజిస్ట్రేషన్ చెక్ చేయండి)',
    'Local police station (FIR) for cheating, threats or theft':
        'దగ్గరి పోలీస్ స్టేషన్ (FIR): మోసం, బెదిరింపు, దొంగతనం',
    'Screenshots of chats, ads, profiles and payment requests (with date and time visible).':
        'చాట్\u200cలు, ప్రకటనలు, ప్రొఫైల్\u200cలు, డబ్బు అడిగిన మెసేజ్\u200cల స్క్రీన్\u200cషాట్\u200cలు (తేదీ, సమయం కనిపించేలా).',
    'Transaction IDs / UTR numbers, bank statement lines, invoices or bills.':
        'లావాదేవీ ID / UTR నంబర్లు, బ్యాంక్ స్టేట్\u200cమెంట్ లైన్లు, బిల్లులు.',
    'Phone numbers, UPI IDs, website links and names used by the other side.':
        'అవతలి వాళ్ళు వాడిన ఫోన్ నంబర్లు, UPI IDలు, వెబ్\u200cసైట్ లింకులు, పేర్లు.',
    'Photos of the product, packaging, labels and serial numbers as received.':
        'వచ్చిన వస్తువు, ప్యాకింగ్, లేబుల్, సీరియల్ నంబర్ల ఫోటోలు.',
    'The fraudster creates urgency (refund, KYC block, parcel held, police case, prize) and gets the victim to share an OTP, approve a collect request, scan a QR code or install a screen-sharing app.':
        'మోసగాడు తొందర పెడతాడు (రీఫండ్, KYC బ్లాక్, పార్సెల్ ఆగింది, పోలీస్ కేసు, బహుమతి) — OTP చెప్పించడం, కలెక్ట్ రిక్వెస్ట్ ఓకే చేయించడం, QR స్కాన్ చేయించడం లేదా స్క్రీన్ చూపించే యాప్ వేయించడం చేస్తాడు.',
    'Banks and police never ask for OTP, PIN or money transfers over a call or video call.':
        'బ్యాంకులు, పోలీసులు ఎప్పుడూ కాల్ / వీడియో కాల్\u200cలో OTP, PIN లేదా డబ్బు పంపమని అడగరు.',
    'Call the bank on the number printed on your card / passbook, never a number from the caller.':
        'మీ కార్డ్ / పాస్\u200cబుక్ మీద ఉన్న నంబర్\u200cకే బ్యాంక్\u200cకు కాల్ చేయండి, కాల్ చేసినవాళ్ళు ఇచ్చిన నంబర్\u200cకు కాదు.',
    'Receiving money never needs a PIN, OTP or QR scan.':
        'డబ్బు అందుకోవడానికి PIN, OTP లేదా QR స్కాన్ ఎప్పుడూ అవసరం లేదు.',
    'Cheating and impersonation are criminal offences; quick reporting on 1930 can help freeze the money trail.':
        'మోసం, వేరేవాళ్ళలా నటించడం నేరాలు; 1930 కి వెంటనే చెబితే డబ్బు ఆపే అవకాశం ఉంటుంది.',
    'Pay only inside trusted apps to verified merchants; turn on transaction alerts.':
        'నమ్మకమైన యాప్\u200cలలో, నిర్ధారించిన వ్యాపారులకే చెల్లించండి; లావాదేవీ అలర్ట్\u200cలు ఆన్ చేయండి.',
    'A new page or website shows branded goods at very low prices, asks for full advance payment by UPI, then stops responding or ships something else.':
        'కొత్త పేజీ / వెబ్\u200cసైట్ బ్రాండ్ వస్తువులను చాలా తక్కువ ధరకు చూపి, మొత్తం డబ్బు ముందే UPI లో అడుగుతుంది, తర్వాత జవాబు ఇవ్వదు లేదా వేరే వస్తువు పంపుతుంది.',
    'Genuine sellers usually offer cash-on-delivery or a marketplace with buyer protection and a GST invoice.':
        'నిజమైన అమ్మకందారులు సాధారణంగా క్యాష్ ఆన్ డెలివరీ లేదా రక్షణ ఉన్న మార్కెట్\u200cప్లేస్, GST బిల్లు ఇస్తారు.',
    "Search the seller's name + 'fraud'; check the website age and contact address.":
        "అమ్మేవారి పేరుతో పాటు 'fraud' అని వెతకండి; వెబ్\u200cసైట్ ఎంత పాతదో, చిరునామా ఉందో చూడండి.",
    'Prefer cash-on-delivery or a marketplace with returns.':
        'క్యాష్ ఆన్ డెలివరీ లేదా తిరిగి ఇచ్చే వీలున్న మార్కెట్\u200cప్లేస్ మంచిది.',
    'Non-delivery after payment is cheating; the consumer commission can order refund and compensation.':
        'డబ్బు కట్టాక వస్తువు ఇవ్వకపోవడం మోసం; వినియోగదారుల కమిషన్ డబ్బు, నష్టపరిహారం ఇప్పించగలదు.',
    'Buy from verified local sellers or marketplaces with buyer protection.':
        'నిర్ధారించిన దగ్గరి అమ్మకందారులు లేదా కొనేవారికి రక్షణ ఉన్న మార్కెట్\u200cప్లేస్\u200cలలో కొనండి.',
    'Look-alike products with copied branding are sold as genuine, often with poor print, missing serial numbers or fake holograms.':
        'బ్రాండ్\u200cను కాపీ చేసిన నకిలీ వస్తువులు అసలువిగా అమ్ముతారు; ముద్రణ బాగుండదు, సీరియల్ నంబర్ ఉండదు లేదా నకిలీ హోలోగ్రామ్ ఉంటుంది.',
    "'Compatible' or unbranded products sold honestly as such are legal; the problem is passing them off as the brand.":
        "'కంపాటిబుల్' లేదా బ్రాండ్ లేని వస్తువును అలాగే చెప్పి అమ్మడం చట్టబద్ధమే; బ్రాండ్\u200cదిగా చెప్పడమే మోసం.",
    "Check the serial / IMEI on the brand's official site.":
        'సీరియల్ / IMEI ని బ్రాండ్ అధికారిక వెబ్\u200cసైట్\u200cలో చెక్ చేయండి.',
    'Verify ISI marks and gold HUID in the BIS Care app.':
        'ISI ముద్ర, బంగారం HUID ని BIS Care యాప్\u200cలో చెక్ చేయండి.',
    'Selling counterfeit goods violates trademark and consumer protection law.':
        'నకిలీ వస్తువులు అమ్మడం ట్రేడ్\u200cమార్క్, వినియోగదారుల రక్షణ చట్టాలకు వ్యతిరేకం.',
    'Buy from authorised dealers and keep the tax invoice.':
        'అధికారిక డీలర్ల దగ్గరే కొని, టాక్స్ బిల్లు దాచుకోండి.',
    'A used or repaired item is sold as new, or a refurbished grade is overstated.':
        'వాడిన లేదా రిపేర్ చేసిన వస్తువును కొత్తదిగా అమ్ముతారు, లేదా రీఫర్బిష్డ్ గ్రేడ్ ఎక్కువగా చెబుతారు.',
    'Refurbished goods clearly labelled with a grade and a warranty are legitimate and can save money.':
        'గ్రేడ్, వారంటీ స్పష్టంగా రాసిన రీఫర్బిష్డ్ వస్తువులు చట్టబద్ధమే, డబ్బు కూడా ఆదా అవుతుంది.',
    'Check warranty status by serial number on the brand site.':
        'సీరియల్ నంబర్\u200cతో బ్రాండ్ సైట్\u200cలో వారంటీ స్థితి చూడండి.',
    'Get the condition grade and warranty in writing on the invoice.':
        'వస్తువు గ్రేడ్, వారంటీని బిల్లులో రాయించుకోండి.',
    'Misdescribing goods is an unfair trade practice under consumer protection law.':
        'వస్తువును తప్పుగా చెప్పి అమ్మడం వినియోగదారుల చట్టం ప్రకారం అన్యాయమైన వ్యాపారం.',
    'Buy refurbished only with a written grade, warranty and return window.':
        'రాసిన గ్రేడ్, వారంటీ, తిరిగి ఇచ్చే గడువు ఉంటేనే రీఫర్బిష్డ్ కొనండి.',
    'Scales are tampered or packaging weight is included, so the buyer gets less than paid for.':
        'తూకం యంత్రం మార్చేస్తారు లేదా ప్యాకింగ్ బరువు కూడా కలుపుతారు, కాబట్టి కట్టిన డబ్బు కంటే తక్కువ వస్తుంది.',
    'Packaged goods must show net quantity; loose goods are weighed on a stamped scale.':
        'ప్యాక్ చేసిన వస్తువుపై నికర బరువు ఉండాలి; విడి వస్తువులను ముద్ర ఉన్న తూకంపై తూయాలి.',
    "Ask to see the scale at zero and re-weigh on another shop's scale.":
        'తూకం సున్నా దగ్గర ఉందో చూపమనండి, వేరే షాపు తూకంపై మళ్ళీ తూయండి.',
    'Check net quantity and MRP on packaged goods.':
        'ప్యాక్ చేసిన వస్తువులపై నికర బరువు, MRP చూడండి.',
    'Short weighing violates the Legal Metrology law; the shop can be fined.':
        'తక్కువ తూకం లీగల్ మెట్రాలజీ చట్టానికి వ్యతిరేకం; షాపుకు జరిమానా పడుతుంది.',
    'Use shops with visible, stamped electronic scales.':
        'కనిపించేలా ఉంచిన, ముద్ర ఉన్న ఎలక్ట్రానిక్ తూకం ఉన్న షాపులకే వెళ్ళండి.',
    'Cheaper substances are mixed in or colours / chemicals are added to make food look fresher. Most adulterants are invisible to the eye and to a camera.':
        'తక్కువ ధర పదార్థాలు కలుపుతారు లేదా తాజాగా కనిపించేలా రంగులు / రసాయనాలు వేస్తారు. చాలా కల్తీలు కంటికి, కెమెరాకు కనిపించవు.',
    'Permitted food additives within FSSAI limits and declared on the label are legal.':
        'FSSAI పరిమితుల్లో, లేబుల్\u200cపై రాసిన అనుమతి ఉన్న పదార్థాలు చట్టబద్ధమే.',
    'Buy FSSAI-licensed packaged food and check the licence number.':
        'FSSAI లైసెన్స్ ఉన్న ప్యాక్ చేసిన ఆహారం కొని, లైసెన్స్ నంబర్ చూడండి.',
    'For a real doubt, use a food-testing laboratory; a photo cannot confirm adulteration.':
        'నిజంగా అనుమానం ఉంటే ఆహార పరీక్ష ల్యాబ్\u200cలో చూపించండి; ఫోటోతో కల్తీ నిర్ధారించలేం.',
    'Selling adulterated or unsafe food is an offence under the food safety law.':
        'కల్తీ లేదా హానికరమైన ఆహారం అమ్మడం ఆహార భద్రత చట్టం ప్రకారం నేరం.',
    'Buy from licensed sellers; keep the bill and a sample if you plan to complain.':
        'లైసెన్స్ ఉన్నవాళ్ళ దగ్గర కొనండి; ఫిర్యాదు చేయాలనుకుంటే బిల్లు, కొంచెం శాంపిల్ దాచండి.',
    'Odometer readings are rolled back, accident / flood damage is hidden, a vehicle still under loan is sold, or the RC is never transferred.':
        'ఓడోమీటర్ కిలోమీటర్లు తగ్గిస్తారు, ప్రమాదం / వరద నష్టం దాచుతారు, ఇంకా లోన్ ఉన్న వాహనం అమ్ముతారు, లేదా RC బదిలీ చేయరు.',
    "Selling a used vehicle 'as is' with honest disclosure and proper RC transfer is legitimate.":
        'పాత వాహనాన్ని ఉన్నది ఉన్నట్లు నిజాయితీగా చెప్పి, సరిగ్గా RC బదిలీ చేసి అమ్మడం చట్టబద్ధమే.',
    'Check registration, owner count and hypothecation on VAHAN.':
        'వాహన్ లో రిజిస్ట్రేషన్, ఎంతమంది యజమానులు, లోన్ ఉందా చూడండి.',
    'Check pending challans on e-Challan; get a mechanic inspection and service history.':
        'ఇ-చలాన్\u200cలో కట్టాల్సిన జరిమానాలు చూడండి; మెకానిక్\u200cతో చెక్ చేయించి, సర్వీస్ చరిత్ర అడగండి.',
    "Odometer tampering and selling a hypothecated vehicle without the lender's consent amount to cheating.":
        'ఓడోమీటర్ మార్చడం, లోన్ ఇచ్చినవాళ్ళ అనుమతి లేకుండా లోన్ వాహనం అమ్మడం మోసం కిందకు వస్తాయి.',
    'Pay after RC transfer papers and NOC (if loan was taken) are in hand.':
        'RC బదిలీ పత్రాలు, (లోన్ ఉంటే) NOC చేతికి వచ్చాకే డబ్బు కట్టండి.',
    'Unapproved layouts, the same plot sold twice, forged title documents, or projects sold without RERA registration.':
        'అనుమతి లేని లేఅవుట్లు, ఒకే ప్లాట్ ఇద్దరికి అమ్మడం, నకిలీ పత్రాలు, RERA రిజిస్ట్రేషన్ లేని ప్రాజెక్టులు.',
    'Pre-launch offers exist, but a registered project shows its RERA number in every advertisement.':
        'ప్రీ-లాంచ్ ఆఫర్లు ఉంటాయి, కానీ రిజిస్టర్ అయిన ప్రాజెక్ట్ ప్రతి ప్రకటనలో RERA నంబర్ చూపుతుంది.',
    'Check the project on the State RERA portal.':
        'రాష్ట్ర RERA పోర్టల్\u200cలో ప్రాజెక్ట్ చూడండి.',
    'Get the title documents and encumbrance checked by an advocate before paying.':
        'డబ్బు కట్టే ముందు లాయర్\u200cతో టైటిల్ పత్రాలు, ఎన్\u200cకంబరెన్స్ చెక్ చేయించండి.',
    'Selling unregistered projects or forged titles leads to RERA penalties and criminal cases.':
        'రిజిస్టర్ కాని ప్రాజెక్టులు లేదా నకిలీ పత్రాలతో అమ్మితే RERA జరిమానాలు, క్రిమినల్ కేసులు వస్తాయి.',
    'Pay by bank transfer only after legal verification and a registered agreement.':
        'లాయర్ చెక్ చేసి, రిజిస్టర్డ్ అగ్రిమెంట్ అయ్యాకే బ్యాంక్ ద్వారా డబ్బు కట్టండి.',
    'Under-weight cement bags, re-packed old cement, under-size steel, or lorries short of the billed sand / aggregate volume.':
        'తక్కువ బరువు సిమెంట్ బస్తాలు, పాత సిమెంట్ మళ్ళీ ప్యాక్, సైజు తక్కువ స్టీల్, బిల్లు కంటే తక్కువ ఇసుక / కంకర తెచ్చే లారీలు.',
    'Brand cement shows the batch / manufacturing date; steel carries ISI marks and grade.':
        'బ్రాండ్ సిమెంట్\u200cపై బ్యాచ్ / తయారీ తేదీ ఉంటుంది; స్టీల్\u200cపై ISI ముద్ర, గ్రేడ్ ఉంటాయి.',
    'Weigh a few bags; check the manufacturing week on the bag.':
        'కొన్ని బస్తాలు తూయండి; బస్తాపై తయారీ వారం చూడండి.',
    'Verify ISI licence in the BIS Care app; measure the lorry load (use the Smart Tools volume calculator).':
        'BIS Care యాప్\u200cలో ISI లైసెన్స్ చూడండి; లారీ లోడ్ కొలవండి (Smart Tools లో volume calculator వాడండి).',
    'Short supply and fake ISI marks violate Legal Metrology and BIS law.':
        'తక్కువ సరఫరా, నకిలీ ISI ముద్ర లీగల్ మెట్రాలజీ, BIS చట్టాలకు వ్యతిరేకం.',
    'Buy from authorised dealers with a GST invoice showing quantity and grade.':
        'బరువు, గ్రేడ్ రాసిన GST బిల్లు ఇచ్చే అధికారిక డీలర్ల దగ్గర కొనండి.',
    "A job or 'task' earning is offered, then fees, deposits or investments are demanded; small early payouts build trust before larger losses.":
        "ఉద్యోగం లేదా 'టాస్క్' సంపాదన ఆశ చూపి, తర్వాత ఫీజు, డిపాజిట్, పెట్టుబడి అడుగుతారు; మొదట కొంచెం డబ్బు ఇచ్చి నమ్మించి, తర్వాత ఎక్కువ తీసుకుంటారు.",
    'Genuine employers do not charge fees to hire you.':
        'నిజమైన కంపెనీలు ఉద్యోగం ఇవ్వడానికి ఫీజు తీసుకోవు.',
    'Check the company on its official website and call its listed number.':
        'కంపెనీని దాని అధికారిక వెబ్\u200cసైట్\u200cలో చూసి, అక్కడ ఉన్న నంబర్\u200cకు కాల్ చేయండి.',
    'Never pay to get a job.':
        'ఉద్యోగం కోసం ఎప్పుడూ డబ్బు కట్టకండి.',
    'These are cheating offences; report quickly to stop further losses.':
        'ఇవి మోసం నేరాలు; ఇంకా నష్టం రాకుండా వెంటనే ఫిర్యాదు చేయండి.',
    'Apply through official company career pages and verified job platforms.':
        'కంపెనీ అధికారిక కెరీర్ పేజీలు, నిర్ధారించిన జాబ్ ప్లాట్\u200cఫామ్\u200cల ద్వారానే అప్లై చేయండి.',
    "A bill shows a GSTIN that does not exist or belongs to someone else, or a 'warranty' is printed that the brand will not honour.":
        "బిల్లులోని GSTIN అసలు లేదు లేదా వేరేవాళ్ళది, లేదా బ్రాండ్ ఒప్పుకోని 'వారంటీ' ముద్రిస్తారు.",
    'Small unregistered sellers may lawfully issue a plain bill without GST.':
        'రిజిస్టర్ కాని చిన్న అమ్మకందారులు GST లేకుండా మామూలు బిల్లు ఇవ్వడం చట్టబద్ధమే.',
    "Search the GSTIN on the GST portal ('Search Taxpayer').":
        "GST పోర్టల్\u200cలో ('Search Taxpayer') GSTIN వెతకండి.",
    'Register the warranty with the brand directly.':
        'వారంటీని నేరుగా బ్రాండ్ దగ్గర రిజిస్టర్ చేయండి.',
    'Issuing fake GST invoices is an offence under the CGST Act.':
        'నకిలీ GST బిల్లులు ఇవ్వడం CGST చట్టం ప్రకారం నేరం.',
    'Buy from registered sellers when you need a tax invoice or warranty.':
        'టాక్స్ బిల్లు లేదా వారంటీ కావాలంటే రిజిస్టర్ అయిన అమ్మకందారుల దగ్గర కొనండి.',
    "Fake 'customer care' numbers on search results or ads send technicians who overcharge, replace parts with used ones, or take remote access to the phone.":
        "సెర్చ్\u200cలో, ప్రకటనల్లో నకిలీ 'కస్టమర్ కేర్' నంబర్లు ఉంటాయి; వాళ్ళు పంపే టెక్నీషియన్లు ఎక్కువ డబ్బు తీసుకుంటారు, పాత పార్టులు వేస్తారు, లేదా ఫోన్\u200cను దూరం నుంచి వాడుకుంటారు.",
    'Independent repair shops are legal when they say they are independent.':
        'తాము స్వంతంగా రిపేర్ చేసేవాళ్ళమని చెప్పే రిపేర్ షాపులు చట్టబద్ధమే.',
    "Take the care number from the brand's official website or the product manual.":
        'కస్టమర్ కేర్ నంబర్\u200cను బ్రాండ్ అధికారిక వెబ్\u200cసైట్ లేదా వస్తువు మాన్యువల్ నుంచే తీసుకోండి.',
    "Impersonating a brand's service is cheating.":
        'బ్రాండ్ సర్వీస్\u200cలా నటించడం మోసం.',
    'Book service from the brand app / website; ask for removed parts back.':
        'బ్రాండ్ యాప్ / వెబ్\u200cసైట్\u200cలోనే సర్వీస్ బుక్ చేయండి; తీసిన పాత పార్టులు తిరిగి అడగండి.',
}
