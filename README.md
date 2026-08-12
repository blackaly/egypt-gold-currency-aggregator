# Getting Started: Egypt Gold Currency Aggregator

This document provides step-by-step instructions to set up, build, deploy, and run the **`egypt-gold-currency-aggregator`** (Application: `GoldandUSDPrices`) on both **Linux** and **Windows** environments.

---

## 1. Prerequisites

1. **IBM App Connect Enterprise (ACE)**: Version 12 or 13 installed.
2. **Java JDK/JRE**: Java 17 (recommended with ACE 13) or Java 8/11.
3. **Required Dependency**:
   - `jsoup-1.22.2.jar` (placed in the integration server's `shared-classes/` directory).
4. **Network Access**: Internet access from the machine to reach the public market APIs:
   - `https://api.bulliontradingcenter.shop` (BTC)
   - `https://edahabapp.com` (eDahab)
   - `https://goldbullioneg.com` (Gold Bullion Egypt)
   - `https://goldnettrading.com` (Gold Net Trading)

---

## 2. Running on Linux

### Method A: Command Line (CLI / Headless)

#### Step 1: Initialize the ACE Environment
Open a terminal and source `mqsiprofile` from your ACE installation directory:

```bash
# Example for ACE 13
source /opt/ibm/ace-13.0.8.0/server/bin/mqsiprofile
# Or if installed in home directory:
source $HOME/Downloads/ace-13.0.8.0/server/bin/mqsiprofile
```

#### Step 2: Create a Working Directory (if not already created)
```bash
mqsicreateworkdir /home/USER/IBM/ACET13/workspace/TEST_SERVER
```

#### Step 3: Copy Third-Party Dependencies
Ensure `jsoup` is available in `shared-classes`:
```bash
mkdir -p /home/USER/IBM/ACET13/workspace/TEST_SERVER/shared-classes
cp /path/to/jsoup-1.22.2.jar /home/USER/IBM/ACET13/workspace/TEST_SERVER/shared-classes/
```

#### Step 4: Package the BAR File
Compile the message flows and Java compute code into a `.bar` file:
```bash
ibmint package \
  --input-path /home/USER/IBM/ACET13/workspace \
  --output-bar-file /home/USER/IBM/ACET13/workspace/GeneratedBarFiles/GoldandUSDPrices.bar \
  --project GoldandUSDPrices \
  --project GoldandUSDPricesJava
```

#### Step 5: Deploy the BAR File
Deploy the compiled BAR file to the integration server work directory:
```bash
ibmint deploy \
  --input-bar-file /home/USER/IBM/ACET13/workspace/GeneratedBarFiles/GoldandUSDPrices.bar \
  --output-work-directory /home/USER/IBM/ACET13/workspace/TEST_SERVER \
  --restart-all-applications
```

#### Step 6: Start the Integration Server
```bash
IntegrationServer --name TEST_SERVER --work-dir /home/user/IBM/ACET13/workspace/TEST_SERVER
```

---

## 3. Running on Windows

### Method A: Command Line (CLI Console)

#### Step 1: Open ACE Command Console
- From the Windows Start Menu, search for and open **IBM App Connect Enterprise Console**.
- *Alternatively*, open Command Prompt (`cmd.exe`) or PowerShell and run:
  ```cmd
  call "C:\Program Files\IBM\ACE\13.0.8.0\server\bin\mqsiprofile.cmd"
  ```

#### Step 2: Create a Working Directory (if needed)
```cmd
mqsicreateworkdir C:\ACE\workdir\TEST_SERVER
```

#### Step 3: Copy Third-Party Dependencies
```cmd
mkdir C:\ACE\workdir\TEST_SERVER\shared-classes
copy C:\Libraries\jsoup-1.22.2.jar C:\ACE\workdir\TEST_SERVER\shared-classes\
```

#### Step 4: Package the BAR File
```cmd
ibmint package --input-path C:\IBM\ACET13\workspace --output-bar-file C:\IBM\ACET13\workspace\GeneratedBarFiles\GoldandUSDPrices.bar --project GoldandUSDPrices --project GoldandUSDPricesJava
```

#### Step 5: Deploy the BAR File
```cmd
ibmint deploy --input-bar-file C:\IBM\ACET13\workspace\GeneratedBarFiles\GoldandUSDPrices.bar --output-work-directory C:\ACE\workdir\TEST_SERVER --restart-all-applications
```

#### Step 6: Start the Integration Server
```cmd
IntegrationServer --name TEST_SERVER --work-dir C:\ACE\workdir\TEST_SERVER
```

---

### Method B: IBM ACE Toolkit (GUI) on Windows

1. Open **IBM App Connect Enterprise Toolkit** from the Windows Start Menu.
2. Select your workspace location (e.g. `C:\Users\<username>\IBM\ACET13\workspace`).
3. Import the projects:
   - **File** > **Import...** > **General** > **Existing Projects into Workspace**.
   - Select the root folder containing `GoldandUSDPrices` and `GoldandUSDPricesJava`.
4. In the **Integration Explorer** view:
   - Right-click **Integration Servers** > **Create a local Integration Server**.
   - Set the server name (e.g. `TEST_SERVER`) and click **Finish**.
5. Drag and drop the `GoldandUSDPrices` application onto the local integration server to deploy.

---

## 4. Testing & Verifying Endpoints

Once the server is running, the HTTP listener will listen on port that you have specified in your integration server by default (or the port specified in `server.conf.yaml`).

### Available Endpoints & Test Commands

#### 1. Aggregate All Providers (`btc`, `edahab`, `goldbullion`, `goldnettrading`):
- **Linux**:
  ```bash
  curl -s "http://localhost:7802/gold?place=all" | python3 -m json.tool
  ```
- **Windows (PowerShell)**:
  ```powershell
  Invoke-RestMethod -Uri "http://localhost:7802/gold?place=all" | ConvertTo-Json -Depth 5
  ```
- **Browser / Postman**:
  Navigate to `http://localhost:7802/gold?place=all`

#### 2. Single Provider Tests:
```bash
# Bullion Trading Center (BTC)
curl -s "http://localhost:7802/gold?place=btc"

# eDahab (Gold & Currencies: USD, EUR, SAR, AED, GBP)
curl -s "http://localhost:7802/gold?place=edahab"

# Gold Bullion Egypt (Gold & USD)
curl -s "http://localhost:7802/gold?place=goldbullion"

# Gold Net Trading
curl -s "http://localhost:7802/gold?place=goldnettrading"
```

#### 3. Parameter Validation Test (Expects 400 Bad Request):
```bash
curl -i "http://localhost:7802/gold?place=invalid"
```

---
