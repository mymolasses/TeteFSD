FROM python:3.12-slim

RUN apt-get update && apt-get install -y --no-install-recommends openssl ca-certificates curl \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

COPY fsd_calc.py fleet_provision.py app.py ./

ENV PYTHONUNBUFFERED=1
EXPOSE 18090
CMD ["python3", "app.py"]
