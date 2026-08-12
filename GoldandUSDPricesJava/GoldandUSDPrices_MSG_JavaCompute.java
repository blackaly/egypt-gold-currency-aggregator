import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import java.util.zip.GZIPInputStream;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.fasterxml.jackson.databind.node.ArrayNode;
import com.fasterxml.jackson.databind.node.ObjectNode;
import com.ibm.broker.javacompute.MbJavaComputeNode;
import com.ibm.broker.plugin.MbElement;
import com.ibm.broker.plugin.MbException;
import com.ibm.broker.plugin.MbJSON;
import com.ibm.broker.plugin.MbMessage;
import com.ibm.broker.plugin.MbMessageAssembly;
import com.ibm.broker.plugin.MbOutputTerminal;
import com.ibm.broker.plugin.MbUserException;
import org.jsoup.Jsoup;
import org.jsoup.nodes.Document;
import org.jsoup.nodes.Element;
import org.jsoup.select.Elements;


public class GoldandUSDPrices_MSG_JavaCompute extends MbJavaComputeNode {

    private static final ObjectMapper OBJECT_MAPPER = new ObjectMapper();

    @Override
    public void evaluate(MbMessageAssembly inAssembly) throws MbException {
        MbOutputTerminal out = getOutputTerminal("out");
        MbMessage inMessage = inAssembly.getMessage();

        try {
            String place = resolvePlace(inAssembly);

            String payload = decompress(inMessage);

            PriceParser parser = ParserFactory.getParser(place);
            PriceParseResult result = parser.parse(payload);

            MbMessage outMessage = new MbMessage();
            JsonBuilder.build(outMessage, result);

            out.propagate(new MbMessageAssembly(inAssembly, outMessage));

        } catch (Exception e) {
            throw new MbUserException(
                    this,
                    "evaluate()",
                    "PriceParsingError",
                    "PARSE_ERR_001",
                    "Failed to process market data: " + e.getMessage(),
                    null);
        }
    }


    private String resolvePlace(MbMessageAssembly inAssembly) throws Exception {
        MbElement root = inAssembly.getGlobalEnvironment().getRootElement();

        // Check if loop mode (all) is active
        MbElement isLoopElement = root.getFirstElementByPath("Variables/Data/isLoop");
        boolean isLoop = isLoopElement != null && "TRUE".equalsIgnoreCase(isLoopElement.getValueAsString());

        if (isLoop) {
            MbElement counterElement = root.getFirstElementByPath("Variables/Data/counter");
            if (counterElement != null) {
                int counter = Integer.parseInt(counterElement.getValueAsString().trim());
                MbElement[] goldList = root.getAllElementsByPath("Variables/Data/Gold");
                if (goldList != null && counter > 0 && counter <= goldList.length) {
                    return goldList[counter - 1].getValueAsString().trim();
                }
            }
        }

        MbElement placeElement = root.getFirstElementByPath("Variables/HTTP/QueryString/place");
        if (placeElement != null && placeElement.getValueAsString() != null) {
            return placeElement.getValueAsString().trim();
        }

        // Fallback: check Data.Place
        MbElement dataPlaceElement = root.getFirstElementByPath("Variables/Data/Place");
        if (dataPlaceElement != null && dataPlaceElement.getValueAsString() != null) {
            return dataPlaceElement.getValueAsString().trim();
        }

        throw new IllegalArgumentException("Market source identifier 'place' could not be resolved from Environment.");
    }


    private String decompress(MbMessage inMessage) throws Exception {
        MbElement blob = inMessage.getRootElement().getFirstElementByPath("/BLOB/BLOB");
        if (blob == null) {
            MbElement jsonRoot = inMessage.getRootElement().getFirstElementByPath("/JSON");
            if (jsonRoot != null) {
                return "";
            }
            throw new IllegalArgumentException("Input message does not contain a BLOB domain payload.");
        }

        byte[] data = (byte[]) blob.getValue();
        if (data == null || data.length == 0) {
            return "";
        }

        // Check GZIP magic bytes: 1F 8B
        boolean isGzip = data.length >= 2 &&
                (data[0] & 0xFF) == 0x1F &&
                (data[1] & 0xFF) == 0x8B;

        if (!isGzip) {
            return new String(data, StandardCharsets.UTF_8);
        }

        ByteArrayOutputStream bos = new ByteArrayOutputStream();
        try (ByteArrayInputStream bis = new ByteArrayInputStream(data);
             GZIPInputStream gis = new GZIPInputStream(bis)) {
            byte[] buffer = new byte[8192];
            int len;
            while ((len = gis.read(buffer)) != -1) {
                bos.write(buffer, 0, len);
            }
        }
        return bos.toString(StandardCharsets.UTF_8);
    }

    @Override
    public void onPreSetupValidation() throws MbException {}

    @Override
    public void onSetup() throws MbException {}

    @Override
    public void onStart() throws MbException {}

    @Override
    public void onStop(boolean wait) throws MbException {}

    @Override
    public void onTearDown() throws MbException {}


    public static class GoldPrice {
        private final String name;
        private final double buy;
        private final double sell;

        public GoldPrice(String name, double buy, double sell) {
            this.name = name != null ? name.trim() : "";
            this.buy = buy;
            this.sell = sell;
        }

        public String getName() { return name; }
        public double getBuy() { return buy; }
        public double getSell() { return sell; }
    }

    public static class CurrencyPrice {
        private final String currency;
        private final double buy;
        private final double sell;

        public CurrencyPrice(String currency, double buy, double sell) {
            this.currency = currency != null ? currency.trim() : "";
            this.buy = buy;
            this.sell = sell;
        }

        public String getCurrency() { return currency; }
        public double getBuy() { return buy; }
        public double getSell() { return sell; }
    }

    public static class PriceParseResult {
        private final List<GoldPrice> goldPrices;
        private final List<CurrencyPrice> currencyPrices;

        public PriceParseResult(List<GoldPrice> goldPrices, List<CurrencyPrice> currencyPrices) {
            this.goldPrices = goldPrices != null ? goldPrices : Collections.emptyList();
            this.currencyPrices = currencyPrices != null ? currencyPrices : Collections.emptyList();
        }

        public List<GoldPrice> getGoldPrices() { return goldPrices; }
        public List<CurrencyPrice> getCurrencyPrices() { return currencyPrices; }
    }

    public interface PriceParser {
        PriceParseResult parse(String content) throws Exception;
    }

    public static class NumberUtils {
        private static final Pattern NUMERIC_PATTERN = Pattern.compile("[-+]?[0-9]*\\.?[0-9]+");

        public static double parseSafeDouble(String rawText, double defaultValue) {
            if (rawText == null || rawText.trim().isEmpty()) {
                return defaultValue;
            }
            String text = rawText.replace(',', '.')
                    .replace("٠", "0").replace("١", "1").replace("٢", "2")
                    .replace("٣", "3").replace("٤", "4").replace("٥", "5")
                    .replace("٦", "6").replace("٧", "7").replace("٨", "8")
                    .replace("٩", "9");

            Matcher matcher = NUMERIC_PATTERN.matcher(text);
            if (matcher.find()) {
                try {
                    return Double.parseDouble(matcher.group());
                } catch (NumberFormatException e) {
                    return defaultValue;
                }
            }
            return defaultValue;
        }
    }

    public static class EDahabParser implements PriceParser {
        @Override
        public PriceParseResult parse(String html) {
            List<GoldPrice> goldList = new ArrayList<>();
            List<CurrencyPrice> currencyList = new ArrayList<>();

            Document doc = Jsoup.parse(html);
            Elements rows = doc.select("div.price-item");

            for (Element row : rows) {
                Element nameElement = row.selectFirst("span.font-medium");
                if (nameElement == null) {
                    continue;
                }

                String rawName = nameElement.text().trim();
                String name = rawName.replaceAll("[:：]+$", "").trim();

                Elements values = row.select("span.number-font");
                if (values.isEmpty()) {
                    continue;
                }

                double val1 = NumberUtils.parseSafeDouble(values.get(0).text(), -1);
                double val2 = values.size() > 1 ? NumberUtils.parseSafeDouble(values.get(1).text(), -1) : -1;

                if (isCurrency(name)) {
                    double buy = val2 > 0 ? val2 : val1;
                    double sell = val2 > 0 ? val1 : -1;
                    currencyList.add(new CurrencyPrice(name, buy, sell));
                } else {
                    double buy = val2 > 0 ? val2 : val1;
                    double sell = val2 > 0 ? val1 : -1;
                    goldList.add(new GoldPrice(name, buy, sell));
                }
            }

            return new PriceParseResult(goldList, currencyList);
        }

        private boolean isCurrency(String name) {
            return name.contains("دولار") || name.contains("يورو") ||
                   name.contains("ريال") || name.contains("درهم") ||
                   name.contains("إسترليني") || name.contains("استرليني") ||
                   name.contains("دينار");
        }
    }

    public static class GoldBullionParser implements PriceParser {
        @Override
        public PriceParseResult parse(String html) {
            List<GoldPrice> goldList = new ArrayList<>();
            List<CurrencyPrice> currencyList = new ArrayList<>();

            Document doc = Jsoup.parse(html);
            Elements rows = doc.select("div.prices-table table tr");

            for (Element row : rows) {
                if (row.hasClass("header")) {
                    continue;
                }

                Elements tds = row.select("td");
                if (tds.size() < 3) {
                    continue;
                }

                String rawName = tds.get(0).ownText().trim();
                if (rawName.isEmpty()) {
                    rawName = tds.get(0).text().trim();
                }
                String name = rawName.replaceAll("(?i)\\s*0\\s*[ج$]\\s*$", "").trim();

                double buy = NumberUtils.parseSafeDouble(tds.get(1).text(), 0.0);
                double sell = NumberUtils.parseSafeDouble(tds.get(2).text(), 0.0);

                if (name.contains("دولار") || name.contains("USD")) {
                    currencyList.add(new CurrencyPrice(name, buy, sell));
                } else if (!name.isEmpty() && !name.contains("السعر")) {
                    goldList.add(new GoldPrice(name, buy, sell));
                }
            }

            return new PriceParseResult(goldList, currencyList);
        }
    }

    public static class BTCGoldPrice implements PriceParser {
        @Override
        public PriceParseResult parse(String jsonText) throws Exception {
            List<GoldPrice> goldList = new ArrayList<>();
            List<CurrencyPrice> currencyList = new ArrayList<>();

            if (jsonText == null || jsonText.trim().isEmpty()) {
                return new PriceParseResult(goldList, currencyList);
            }

            String cleanedJson = jsonText.trim();
            if (cleanedJson.startsWith("<")) {
                Document doc = Jsoup.parse(cleanedJson);
                cleanedJson = doc.body().text();
            }

            JsonNode root = OBJECT_MAPPER.readTree(cleanedJson);

            JsonNode pricesNode = root.get("d");
            if (pricesNode != null && pricesNode.isArray()) {
                for (JsonNode price : pricesNode) {
                    if (!price.has("name")) continue;
                    String name = price.get("name").asText();

                    double sell = price.has("ask") ? NumberUtils.parseSafeDouble(price.get("ask").asText(), 0) : 0;
                    double buy = price.has("bid") ? NumberUtils.parseSafeDouble(price.get("bid").asText(), 0) : 0;

                    if ("24k/E".equalsIgnoreCase(name) || "21k/E".equalsIgnoreCase(name) ||
                        "18k/E".equalsIgnoreCase(name) || "1 Gold PoundE".equalsIgnoreCase(name) ||
                        "1Oz/Emirates".equalsIgnoreCase(name)) {
                        goldList.add(new GoldPrice(name, buy, sell));
                    }
                }
            }

            JsonNode dataNode = root.get("data");
            if (dataNode != null && dataNode.isObject()) {
                if (dataNode.has("21k_spot_price_egp")) {
                    double p21 = NumberUtils.parseSafeDouble(dataNode.get("21k_spot_price_egp").asText(), 0);
                    goldList.add(new GoldPrice("21k Spot EGP", p21, p21));
                }
                if (dataNode.has("spot_price_egp")) {
                    double spot = NumberUtils.parseSafeDouble(dataNode.get("spot_price_egp").asText(), 0);
                    goldList.add(new GoldPrice("24k Spot EGP", spot, spot));
                }
            }

            return new PriceParseResult(goldList, currencyList);
        }
    }

    public static class GoldNetTrading implements PriceParser {
        @Override
        public PriceParseResult parse(String jsonText) throws Exception {
            List<GoldPrice> goldList = new ArrayList<>();
            List<CurrencyPrice> currencyList = new ArrayList<>();

            if (jsonText == null || jsonText.trim().isEmpty()) {
                return new PriceParseResult(goldList, currencyList);
            }

            String cleanedJson = jsonText.trim();
            if (cleanedJson.startsWith("<")) {
                Document doc = Jsoup.parse(cleanedJson);
                cleanedJson = doc.body().text();
            }

            JsonNode root = OBJECT_MAPPER.readTree(cleanedJson);

            double ask = root.has("askPrice") ? NumberUtils.parseSafeDouble(root.get("askPrice").asText(), 0) : 0;
            double bid = root.has("bidPrice") ? NumberUtils.parseSafeDouble(root.get("bidPrice").asText(), 0) : 0;

            goldList.add(new GoldPrice("24k", bid, ask));

            return new PriceParseResult(goldList, currencyList);
        }
    }

    public static class ParserFactory {
        public static PriceParser getParser(String source) {
            if (source == null) {
                throw new IllegalArgumentException("Source cannot be null");
            }
            switch (source.toLowerCase().trim()) {
                case "goldbullion":
                    return new GoldBullionParser();
                case "edahab":
                    return new EDahabParser();
                case "goldnettrading":
                    return new GoldNetTrading();
                case "btc":
                    return new BTCGoldPrice();
                default:
                    throw new IllegalArgumentException("Unknown price market source: " + source);
            }
        }
    }


    public static class JsonBuilder {
        public static void build(MbMessage outMessage, PriceParseResult parseResult) throws Exception {
            ObjectNode rootNode = OBJECT_MAPPER.createObjectNode();

            ArrayNode pricesArray = rootNode.putArray("prices");
            for (GoldPrice p : parseResult.getGoldPrices()) {
                ObjectNode item = pricesArray.addObject();
                item.put("name", p.getName());
                item.put("buy", p.getBuy());
                item.put("sell", p.getSell());
            }

            if (!parseResult.getCurrencyPrices().isEmpty()) {
                ArrayNode currArray = rootNode.putArray("currencies");
                for (CurrencyPrice cp : parseResult.getCurrencyPrices()) {
                    ObjectNode item = currArray.addObject();
                    item.put("currency", cp.getCurrency());
                    item.put("buy", cp.getBuy());
                    item.put("sell", cp.getSell());
                }
            }

            byte[] jsonBytes = OBJECT_MAPPER.writeValueAsBytes(rootNode);

            outMessage.getRootElement().createElementAsLastChildFromBitstream(
                    jsonBytes,
                    MbJSON.PARSER_NAME,
                    "", "", "", 0, 1208, 0);
        }
    }
}
