

---

# 🌟 Smart Online Boutique on GKE

**AI-powered microservices commerce platform**

---

## 📝 Introduction

The **Smart Online Boutique** reimagines cloud-native retail by combining the proven [Online Boutique demo](https://github.com/GoogleCloudPlatform/microservices-demo) with two innovative enhancements:

* 🤖 **AI Microservice (ai-svc):** Personalized recommendations and intelligent responses via OpenAPI-based AI integration.
* 📚 **ADK Catalog Agent:** Knowledge-powered product catalog exploration with agentic workflows.

**Problem it solves:**
E-commerce microservices demos are often static, showcasing infrastructure but not intelligence. This project brings **AI-driven interactivity** and **catalog reasoning** to a real microservices store, making the demo both educational and future-proof for AI-native commerce.

**Why it’s innovative:**

* Adds **AI-native microservice** alongside traditional polyglot microservices.
* Demonstrates **agentic catalog integration** using ADK for smarter product discovery.
* Fully deployed on **Google Kubernetes Engine (GKE)** — showcasing scalability, extensibility, and innovation for GKE’s 10th anniversary.

---

## 🏗️ Architecture Overview

<img width="1536" height="1024" alt="gk" src="https://github.com/user-attachments/assets/a9e5221b-2851-490a-86cd-2d3f439de3b7" />

```
```

---

## ⚙️ Tech Stack

* ☸️ **Google Kubernetes Engine (GKE)** – container orchestration
* 🐳 **Docker** – containerization
* 🛠 **Kubernetes Manifests** – deployment configs (`k8s/`)
* 🌐 **FastAPI** – AI microservice backend
* 📖 **OpenAPI 3.0** – AI service spec (`openapi.json`)
* 🛒 **Online Boutique** – polyglot microservices (Go, Python, Java, Node.js)
* 🤝 **ADK (Agent Development Kit)** – catalog reasoning agent

---

## 📂 Project Structure

```
├── microservices-demo/       # Online Boutique microservices app
├── ai-svc/                   # AI-powered recommendation service
├── adk-catalog-agent/        # ADK integration for product catalog
├── k8s/                      # Kubernetes manifests for all services
├── scripts/                  # Helper scripts (deploy, cleanup, etc.)
├── openapi.json              # AI service OpenAPI spec
└── README.md                 # You're reading it!
```

---

## 🌐 Deployment & Usage Guide

### 1️⃣ Access Deployed Services

* 🛍️ **Online Boutique Store (Frontend):** [http://34.93.100.75](http://34.93.100.75)
* 🤖 **AI Microservice Swagger Docs:** [http://34.180.8.17/docs](http://34.180.8.17/docs)
* 📚 **ADK Agent UI:** [http://34.47.242.15](http://34.47.242.15)

### 2️⃣ Running Locally (Optional)

```bash
# Clone repo
git clone https://github.com/<your-repo>/smart-boutique.git
cd smart-boutique

# Deploy Online Boutique
kubectl apply -f k8s/microservices-demo/

# Deploy AI microservice
kubectl apply -f k8s/ai-svc/

# Deploy ADK agent
kubectl apply -f k8s/adk-catalog-agent/
```

---

## 🎯 Key Features

* 🛍️ **Online Boutique Store**

  * Fully functional polyglot microservices demo
  * Frontend + 10+ backend services

* 🤖 **AI Microservice (ai-svc)**

  * OpenAPI-based recommendation endpoints
  * Interactive Swagger docs for quick testing

* 📚 **ADK Catalog Agent**

  * Natural language catalog queries
  * Product discovery beyond simple filters

---

## ✅ Validation Proof

```
Validation Results:
PASS: 18
FAIL: 0
Status: All checks passed ✅
```

---

## 📸 Screenshots & Demo

* 🛍️ [Online Boutique Store](http://34.93.100.75)
* 🤖 [AI Swagger Docs](http://34.180.8.17/docs)
* 📚 [ADK Catalog Agent](http://34.47.242.15)

*(Click the links to explore live deployments!)*

---

## 🙌 Future Improvements

* 🔗 Integrate **Vertex AI / Gemini** for advanced AI workflows
* 💳 Add **payments & checkout intelligence** with fraud detection
* 📊 Observability: integrate **Prometheus + Grafana dashboards**
* 🌍 Multi-region deployment for **global scale**

---

## 📜 License

MIT License © 2025 Smart Online Boutique Hackathon Team

---

✨ Built with ❤️ for **GKE Turns 10 Hackathon**

---

